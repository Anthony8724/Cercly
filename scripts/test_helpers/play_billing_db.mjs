import { spawn } from 'node:child_process';

export function valor(dato) {
  if (dato === null) return 'null';
  if (typeof dato === 'boolean') return String(dato);
  return "'" + String(dato).replaceAll("'", "''") + "'";
}

export function consulta(sql) {
  const contenedor = process.env.CERCLY_SQL_TEST_CONTAINER;
  if (!/^cercly-security-[a-f0-9]{12}$/.test(contenedor ?? '')) {
    throw new Error('Se requiere el contenedor sintético del arnés Cercly');
  }
  return new Promise((resolve, reject) => {
    const proceso = spawn('podman', ['--remote=false', 'exec', '-i', contenedor,
      'psql', '-XqAt', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1',
      '-v', 'VERBOSITY=terse'], { stdio: ['pipe','pipe','pipe'] });
    let salida = '';
    let error = '';
    proceso.stdout.setEncoding('utf8').on('data', (texto) => { salida += texto; });
    proceso.stderr.setEncoding('utf8').on('data', (texto) => { error += texto; });
    proceso.on('error', reject);
    proceso.stdin.on('error', reject);
    proceso.on('close', (codigo) => {
      if (codigo) reject(new Error(error.trim()));
      else resolve(salida.trim());
    });
    proceso.stdin.end(sql);
  });
}

export async function json(sql) {
  const texto = await consulta(sql);
  return texto ? JSON.parse(texto.split('\n').at(-1)) : null;
}

export function invocar(nombre, argumentos) {
  if (!/^play_[a-z_]+$/.test(nombre)) throw new Error('Función inválida para el arnés');
  return json(`select to_jsonb(cercly_comercial_privado.${nombre}(${argumentos.map(valor).join(',')}));`);
}

export function autenticado(usuario, sesion, sql) {
  return json(`
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', ${valor(usuario)}, true);
select set_config('request.jwt.claims', ${valor(JSON.stringify({ sub: usuario, session_id: sesion }))}, true);
${sql}
commit;
`);
}
