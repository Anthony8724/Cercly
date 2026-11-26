import 'dart:async';

import 'package:cercly/config/billing_license_options.dart';
import 'package:cercly/features/propietario/billing/play_qa.dart';
import 'package:cercly/features/propietario/billing/play_qa_panel.dart';
import 'package:cercly/features/propietario/services/panel_propietario_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void probarAislamientoDeLicencia() {
  test(
    'Billing de licencia requiere origen HTTPS canónico y clave pública',
    () {
      const ref = 'abcdefghijklmnopqrst';
      bool valida(
        String url, {
        String proyecto = ref,
        String clave = 'sb_publishable_sintetica',
      }) => BillingLicenseOptions.isDedicatedBackend(
        ref: proyecto,
        url: url,
        publicKey: clave,
      );
      expect(valida('https://$ref.supabase.co'), isTrue);
      for (final url in [
        'http://$ref.supabase.co',
        'https://$ref.supabase.co/',
        'https://$ref.supabase.co:8443',
        'https://$ref.supabase.co.ejemplo.test',
        'https://$ref.supabase.co?x=1',
        'http://127.0.0.1:54321',
      ]) {
        expect(valida(url), isFalse, reason: url);
      }
      for (final refProtegida in [
        'aimubazregckmjchnszf',
        'dlajxviqhkdcqnmczhvr',
      ]) {
        expect(
          valida('https://$refProtegida.supabase.co', proyecto: refProtegida),
          isFalse,
        );
      }
      expect(
        valida('https://$ref.supabase.co', clave: 'sb_secret_sintetica'),
        isFalse,
      );
    },
  );
}

const oferta = PlayOfertaQa('cercly_impulso_8d', r'$4,00', 'opcion-local');
const vinculo = PlayVinculoQa(
  'intencion',
  'negocio',
  'cercly_impulso_8d',
  'cuenta',
  'contexto',
);

PlayCompraQa compra({
  bool pendiente = false,
  String producto = 'cercly_impulso_8d',
}) => PlayCompraQa(
  producto: producto,
  cuenta: 'cuenta',
  contexto: 'contexto',
  token: 'recibo-privado-sintetico',
  pendiente: pendiente,
);

class _Play implements PlayDispositivoQa {
  bool habilitado = true;
  int consultadas = 0, lanzadas = 0;
  String salida = 'ok';
  PlayRespuestaQa restaurada = (estado: 'ok', compras: []);
  final actualizaciones = StreamController<PlayRespuestaQa>.broadcast();

  @override
  Future<bool> disponible() async => habilitado;

  @override
  Future<List<PlayOfertaQa>> productos(List<String> skus) async {
    consultadas++;
    expect(skus, ['cercly_impulso_8d']);
    return [oferta, const PlayOfertaQa('ajeno', r'$1', 'otro')];
  }

  @override
  Future<String> iniciar(PlayOfertaQa oferta, PlayVinculoQa vinculo) async {
    lanzadas++;
    expect(vinculo.cuenta, 'cuenta');
    expect(vinculo.contexto, 'contexto');
    return salida;
  }

  @override
  Future<PlayRespuestaQa> recuperar() async => restaurada;

  @override
  Future<void> invalidar() async {}

  @override
  Stream<PlayRespuestaQa> get eventos => actualizaciones.stream;
}

class _Servidor implements PlayServidorQa {
  String? sesion = 'titular-a';
  bool habilitado = true;
  int capacidades = 0, recibidas = 0;
  bool caidaRed = false;
  String estadoServidor = 'pendiente';
  PlayVinculoQa? recuperada = vinculo;
  final solicitudes = <String>[];
  Completer<PlayVinculoQa?>? espera;

  @override
  String? get identidad => sesion;

  @override
  Future<bool> disponible() async {
    capacidades++;
    return habilitado;
  }

  @override
  Future<PlayVinculoQa> preparar(
    String negocio,
    String plan,
    String solicitud,
  ) async {
    expect(negocio, 'negocio');
    expect(plan, 'impulso');
    solicitudes.add(solicitud);
    return vinculo;
  }

  @override
  Future<PlayVinculoQa?> resolver(String cuenta, String contexto) async {
    expect(cuenta, 'cuenta');
    expect(contexto, 'contexto');
    return espera == null ? recuperada : await espera!.future;
  }

  @override
  Future<void> recibir(String intencion, String token) async {
    if (caidaRed) throw TimeoutException('Red sintética no disponible');
    expect(intencion, 'intencion');
    expect(token, 'recibo-privado-sintetico');
    recibidas++;
  }

  @override
  Future<String> estado(String intencion, String negocio) async {
    expect(negocio, 'negocio');
    return estadoServidor;
  }
}

void main() {
  probarAislamientoDeLicencia();
  late _Play play;
  late _Servidor servidor;
  late FlujoPlayQa flujo;

  setUp(() {
    play = _Play();
    servidor = _Servidor();
    flujo = FlujoPlayQa(
      negocio: 'negocio',
      dispositivo: play,
      servidor: servidor,
      catalogo: [
        ProductoPlay({
          'plan': 'impulso',
          'version': 1,
          'producto': 'cercly_impulso_8d',
        }),
      ],
    );
  });
  tearDown(() => play.actualizaciones.close());

  test('los interruptores no consultan catálogo ni crean intención', () async {
    play.habilitado = false;
    expect(await flujo.cargar(), isNull);
    expect(servidor.capacidades, 0);
    play.habilitado = true;
    servidor.habilitado = false;
    expect(await flujo.cargar(), isNull);
    expect(play.consultadas, 0);
    await expectLater(flujo.iniciar(oferta), throwsA(FalloPanel.noDisponible));
    expect(servidor.solicitudes, isEmpty);
  });

  test(
    'el catálogo filtra SKU ajenos y conserva el precio mostrado por Play',
    () async {
      expect((await flujo.cargar())!.single.precio, r'$4,00');
      await expectLater(
        flujo.iniciar(const PlayOfertaQa('ajeno', '123', 'otra')),
        throwsA(FalloPanel.noDisponible),
      );
    },
  );

  test('intención vinculada e idempotente, el resultado del dispositivo no confirma nada', () async {
    play.salida = 'cancelada';
    expect(await flujo.iniciar(oferta), 'cancelada');
    play.salida = 'ok';
    expect(await flujo.iniciar(oferta), 'ok');
    expect(servidor.solicitudes.length, 2);
    expect(servidor.solicitudes.toSet().length, 1);
    expect(servidor.recibidas, 0);
  });

  test('recuperación vuelve a validar el contexto y solo servidor confirma el derecho', () async {
    play.restaurada = (estado: 'ok', compras: [compra(pendiente: true)]);
    final recuperadas = await flujo.recuperar();
    expect(await flujo.verificar(recuperadas.compras.single), 'pendiente_play');
    servidor.estadoServidor = 'aplicada';
    expect(await flujo.verificar(compra()), 'aplicada');
    expect(servidor.recibidas, 2);
    servidor.estadoServidor = 'reembolsada';
    expect(await flujo.verificar(compra()), 'reembolsada');
  });

  test('la compra de otro negocio o producto no se reasigna', () async {
    servidor.recuperada = const PlayVinculoQa(
      'intencion',
      'ajeno',
      'cercly_impulso_8d',
      'cuenta',
      'contexto',
    );
    expect(await flujo.verificar(compra()), isNull);
    servidor.recuperada = vinculo;
    expect(await flujo.verificar(compra(producto: 'premio-falso')), isNull);
    expect(servidor.recibidas, 0);
  });

  test(
    'una sesión nueva recupera desde Play tras perder conectividad',
    () async {
      play.restaurada = (estado: 'ok', compras: [compra()]);
      servidor.caidaRed = true;
      await expectLater(
        flujo.verificar((await flujo.recuperar()).compras.single),
        throwsA(isA<TimeoutException>()),
      );
      expect(servidor.recibidas, 0);
      expect(servidor.solicitudes, isEmpty);

      final reinstalado = FlujoPlayQa(
        negocio: 'negocio',
        dispositivo: play,
        servidor: servidor,
        catalogo: flujo.catalogo,
      );
      servidor.caidaRed = false;
      servidor.estadoServidor = 'aplicada';
      expect(
        await reinstalado.verificar(
          (await reinstalado.recuperar()).compras.single,
        ),
        'aplicada',
      );
      expect(servidor.recibidas, 1);
      expect(servidor.solicitudes, isEmpty);
    },
  );

  test(
    'una sesión anterior no envía un token devuelto fuera de plazo',
    () async {
      servidor.espera = Completer();
      final proceso = flujo.verificar(compra());
      final resultado = expectLater(proceso, throwsA(FalloPanel.sesion));
      servidor.sesion = 'titular-b';
      servidor.espera!.complete(vinculo);
      await resultado;
      expect(servidor.recibidas, 0);
    },
  );

  testWidgets(
    'muestra el precio localizado y una pendiente sin simular derecho',
    (tester) async {
      int actualizaciones = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayQaPanel(
              flujo: flujo,
              nombreNegocio: 'Comercio seleccionado',
              puedeComprar: true,
              actualizarCompras: () => actualizaciones++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(r'$4,00'), findsOneWidget);
      expect(find.text('Comercio seleccionado'), findsOneWidget);
      await tester.tap(find.text('Iniciar prueba'));
      await tester.pumpAndSettle();
      expect(
        find.text('Esperando la respuesta de Google Play.'),
        findsOneWidget,
      );
      play.actualizaciones.add((
        estado: 'ok',
        compras: [compra(pendiente: true)],
      ));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Compra pendiente en Google Play. El plan aún no está activo.',
        ),
        findsOneWidget,
      );
      expect(actualizaciones, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
