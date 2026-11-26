import { createPrivateKey, createPublicKey, sign, verify } from 'node:crypto';
import { Buffer } from 'node:buffer';

const oauth = 'https://oauth2.googleapis.com/token';
const jwks = 'https://www.googleapis.com/oauth2/v3/certs';
const scope = 'https://www.googleapis.com/auth/androidpublisher';
const emailServicio = /^[a-z0-9][a-z0-9._-]{0,126}@[a-z0-9.-]+\.gserviceaccount\.com$/;
const codificar = valor => Buffer.from(JSON.stringify(valor)).toString('base64url');
const decodificar = parte => JSON.parse(Buffer.from(parte, 'base64url').toString('utf8'));

// El PEM es una alternativa de servidor para un runtime sin identidad adjunta.
// El llamador lo obtiene de un gestor de secretos o inyecta su propio puerto ADC.
export function crearAccesoGoogle({ correo, pem, solicitar = fetch, ahora = Date.now }) {
  if (!emailServicio.test(correo ?? '')) throw new Error('Identidad de servicio inválida');
  let clave;
  try {
    clave = createPrivateKey(pem);
    if (clave.asymmetricKeyType !== 'rsa') throw new Error();
  } catch {
    throw new Error('Custodia de identidad Play inválida');
  }
  let cache;
  return async (signal) => {
    const instante = Math.floor(ahora() / 1000);
    if (cache?.vence > instante + 90) return cache.token;
    try {
      const partes = codificar({ alg: 'RS256', typ: 'JWT' }) + '.' +
        codificar({ iss: correo, aud: oauth, scope, iat: instante, exp: instante + 3600 });
      const assertion = partes + '.' + sign('RSA-SHA256', Buffer.from(partes), clave).toString('base64url');
      const respuesta = await solicitar(oauth, {
        method: 'POST', redirect: 'error', signal,
        body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }),
      });
      if (!respuesta.ok) throw new Error();
      const datos = await respuesta.json();
      if (datos.token_type?.toLowerCase() !== 'bearer' || typeof datos.access_token !== 'string' ||
          !Number.isFinite(datos.expires_in) || datos.expires_in <= 0) throw new Error();
      cache = { token: datos.access_token, vence: instante + Math.min(datos.expires_in, 3600) };
      return cache.token;
    } catch {
      throw new Error('OAuth de Google Play no disponible');
    }
  };
}

export function crearVerificadorPubSub({ audiencia, correo, sujeto, solicitar = fetch, ahora = Date.now }) {
  if (typeof audiencia !== 'string' || !audiencia.startsWith('https://') ||
      !emailServicio.test(correo ?? '') || !/^\d{10,40}$/.test(sujeto ?? '')) {
    throw new Error('Identidad Pub/Sub inválida');
  }
  let cache;
  let proximaRecarga = 0;
  async function cargar(instante) {
    if (instante < proximaRecarga) return;
    // Limita recargas de JWKS causadas por identificadores de clave desconocidos.
    proximaRecarga = instante + 30;
    const respuesta = await solicitar(jwks, { redirect: 'error', signal: AbortSignal.timeout(4000) });
    if (!respuesta.ok) throw new Error();
    const datos = await respuesta.json();
    if (!Array.isArray(datos.keys) || datos.keys.length === 0 || datos.keys.length > 32) throw new Error();
    const maxAge = /max-age=(\d+)/i.exec(respuesta.headers.get('cache-control') ?? '');
    cache = { claves: datos.keys, vence: instante + Math.min(3600, Number(maxAge?.[1] ?? 300)) };
  }

  return async token => {
    try {
      if (typeof token !== 'string' || token.length > 8192 ||
          !/^[\w-]+\.[\w-]+\.[\w-]+$/.test(token)) return false;
      const [a, b, c] = token.split('.');
      const cabecera = decodificar(a), claims = decodificar(b);
      const instante = Math.floor(ahora() / 1000);
      if (cabecera.alg !== 'RS256' || typeof cabecera.kid !== 'string' || cabecera.kid.length > 128 ||
          !['accounts.google.com','https://accounts.google.com'].includes(claims.iss) ||
          claims.aud !== audiencia || claims.email !== correo || claims.sub !== sujeto || claims.email_verified !== true ||
          !Number.isSafeInteger(claims.exp) || !Number.isSafeInteger(claims.iat) ||
          claims.exp <= instante || claims.iat > instante + 30 || claims.exp - claims.iat > 3600 ||
          claims.iat >= claims.exp ||
          (claims.nbf !== undefined && (!Number.isSafeInteger(claims.nbf) || claims.nbf > instante))) return false;
      const encontrar = () => cache?.vence > instante && cache.claves.find(k =>
        k.kid === cabecera.kid && k.kty === 'RSA' && (!k.alg || k.alg === 'RS256') && (!k.use || k.use === 'sig'));
      if (!encontrar()) await cargar(instante);
      const clave = encontrar();
      return !!clave && verify('RSA-SHA256', Buffer.from(a + '.' + b),
        createPublicKey({ key: clave, format: 'jwk' }), Buffer.from(c, 'base64url'));
    } catch {
      return false;
    }
  };
}
