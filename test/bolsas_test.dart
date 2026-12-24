import 'dart:convert';
import 'dart:io';

import 'package:cuentasdark/core/calc.dart';
import 'package:cuentasdark/core/db.dart';
import 'package:cuentasdark/core/fotos.dart';
import 'package:cuentasdark/core/settings.dart';
import 'package:cuentasdark/core/tpv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Supabase de mentira: guarda lo que se sube y lo entrega por páginas de 1000.
class SupaFalso {
  late HttpServer srv;
  final tablas = <String, Map<String, Map<String, dynamic>>>{};
  final faltan = <String>{};
  final ordenes = <String>[];
  Future<String> abrir() async {
    srv = await HttpServer.bind('127.0.0.1', 0);
    srv.listen((r) async {
      final t = r.uri.pathSegments.last;
      final q = r.uri.queryParameters;
      final cuerpo = await utf8.decoder.bind(r).join();
      if (faltan.contains(t)) {
        r.response.statusCode = 404;
      } else if (r.method == 'POST') {
        for (final x in (jsonDecode(cuerpo) as List).cast<Map<String, dynamic>>()) {
          (tablas[t] ??= {})['${x[q['on_conflict']]}'] = x;
        }
        r.response.statusCode = 201;
      } else {
        ordenes.add('$t ${q['order']}');
        var l = (tablas[t] ?? {}).values.toList();
        final gt = q['updated_at'];
        if (gt != null) l = l.where((x) => n(x['updated_at']) > n(gt.substring(3))).toList();
        final tel = q['telefono'];
        if (tel != null) l = l.where((x) => x['telefono'] == tel.substring(3)).toList();
        final o = (q['order'] ?? '').split(',').where((x) => x.isNotEmpty).toList();
        l.sort((a, b) {
          for (final c in o) {
            final x = a[c], y = b[c];
            final v = x is num && y is num ? x.compareTo(y) : '$x'.compareTo('$y');
            if (v != 0) return v;
          }
          return 0;
        });
        final of = int.parse(q['offset'] ?? '0'), li = int.parse(q['limit'] ?? '1000');
        r.response.headers.contentType = ContentType.json;
        r.response.write(jsonEncode(l.skip(of).take(li).toList()));
      }
      await r.response.close();
    });
    return 'http://127.0.0.1:${srv.port}';
  }
}

void main() {
  late Directory tmp;
  late Settings s;
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    HttpOverrides.global = null;
  });
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('cd_');
    SharedPreferences.setMockInitialValues({});
    s = Settings();
    await s.load();
    await Db.open(ruta: '${tmp.path}/a/x.db');
  });
  tearDown(() async => Db.raw.close());

  Future<void> equipo(String e) async {
    await Db.raw.close();
    await Db.open(ruta: '${tmp.path}/$e/x.db');
  }

  double banca(Rec? d) => n(d!['banca']);

  test('Comida ya existe y guardar desde Banca la baja sin cambiar la venta', () async {
    expect((await Db.bolsas()).single['nombre'], 'Comida');
    await Db.guardarDia({'fecha': '2026-12-20', 'b100': 50, 'caja': 100, 'cambio': 200, 'sencillo': 300});
    final b0 = banca(await Db.dia('2026-12-20'));
    expect(await Db.guardarBolsaMov({'fecha': '2026-12-21', 'bolsa': 'comida', 'tipo': 'guardar', 'importe': 500, 'de_banca': 1}), isNull);
    expect((await Db.bancaActual()).$1, b0 - 500);
    expect(n((await Db.bolsas()).single['saldo']), 500);
    // Captura del día siguiente: con y sin el movimiento la venta es la misma; la banca baja 500.
    final dia = {'fecha': '2026-12-21', 'b100': 10, 'sencillo': 250, 'caja': 100, 'cambio': 100};
    await Db.guardarDia(dia);
    final con = (await Db.dia('2026-12-21'))!;
    final sin = calcular(dia, await Db.dia('2026-12-20'));
    expect(con['venta'], sin['venta']);
    expect(banca(con), banca(sin) - 500);
    expect((await Db.bancaActual()).$1, banca(con)); // ya no se resta dos veces
  });

  test('con la banca en caja lo contado ya no trae lo guardado: la venta tampoco cambia', () {
    final ayer = {'banca': 5000.0, 'caja': 100.0, 'cambio': 200.0, 'sencillo_total': 300.0};
    final sin = calcular({'billetes': 6200.0, 'sencillo': 250.0, 'banca_en_caja': 1}, ayer);
    final con = calcular({'billetes': 5700.0, 'sencillo': 250.0, 'banca_en_caja': 1}, ayer, aCuentas: 500);
    expect(con['venta'], sin['venta']);
    expect(n(con['banca']), n(sin['banca']) - 500);
    expect(billetesHoy({'billetes': 5700.0, 'banca_en_caja': 1}, ayer, aCuentas: 500), 1200);
  });

  test('corregir, regresar y borrar movimientos ajusta los días ya capturados', () async {
    for (final d in ['2026-12-20', '2026-12-21', '2026-12-22']) {
      await Db.guardarDia({'fecha': d, 'b100': 20, 'cambio': 100});
    }
    final b = banca(await Db.dia('2026-12-22'));
    await Db.guardarBolsaMov({'fecha': '2026-12-21', 'bolsa': 'comida', 'tipo': 'guardar', 'importe': 300, 'de_banca': 1});
    expect(banca(await Db.dia('2026-12-22')), b - 300);
    final m = (await Db.bolsasMov()).single;
    await Db.guardarBolsaMov({...m, 'importe': 100, 'fecha': '2026-12-22'}); // se corrige monto y día
    expect(banca(await Db.dia('2026-12-21')), greaterThan(banca(await Db.dia('2026-12-22')) - 2000 + 99));
    expect(banca(await Db.dia('2026-12-22')), b - 100);
    await Db.guardarBolsaMov({'fecha': '2026-12-22', 'bolsa': 'comida', 'tipo': 'sacar', 'importe': 40, 'de_banca': 0}); // gastado
    expect(banca(await Db.dia('2026-12-22')), b - 100);
    await Db.guardarBolsaMov({'fecha': '2026-12-22', 'bolsa': 'comida', 'tipo': 'sacar', 'importe': 60, 'de_banca': 1}); // regresa
    expect(banca(await Db.dia('2026-12-22')), b - 40);
    expect(n((await Db.bolsas()).single['saldo']), 0);
    for (final x in await Db.bolsasMov()) {
      await Db.guardarBolsaMov({...x, 'deleted': 1});
    }
    expect(banca(await Db.dia('2026-12-22')), b);
    expect(await Db.guardarBolsaMov({'fecha': '2026-12-22', 'bolsa': 'comida', 'tipo': 'guardar', 'importe': 0, 'de_banca': 1}), isNotNull);
  });

  test('un día que viene del Excel no se mueve', () async {
    await Db.raw.insert('dias', {'fecha': '2026-10-24', 'banca': 900.0, 'calc': 0, 'updated_at': 1, 'synced': 1});
    expect(await Db.guardarBolsaMov({'fecha': '2026-10-24', 'bolsa': 'comida', 'tipo': 'guardar', 'importe': 5, 'de_banca': 1}), contains('Excel'));
    expect(await Db.bolsasMov(), isEmpty);
    expect(banca(await Db.dia('2026-10-24')), 900);
  });

  test('actualizar desde la versión anterior conserva los días y agrega Comida', () async {
    await Db.raw.close();
    final f = '${tmp.path}/viejo.db';
    final v = await databaseFactory.openDatabase(f, options: OpenDatabaseOptions(version: 4, onCreate: (db, _) async {
      await db.execute('CREATE TABLE dias(fecha TEXT PRIMARY KEY, banca REAL, calc INTEGER, updated_at INTEGER, synced INTEGER, deleted INTEGER DEFAULT 0)');
      await db.insert('dias', {'fecha': '2026-12-01', 'banca': 77.0, 'calc': 1});
    }));
    await v.close();
    await Db.open(ruta: f);
    expect(banca(await Db.dia('2026-12-01')), 77);
    expect((await Db.bolsas()).single['id'], 'comida');
  });

  test('celular y PC: lo capturado sin internet llega aunque suba después', () async {
    final supa = SupaFalso();
    await s.set('sbUrl', await supa.abrir());
    await s.set('sbKey', 'k');
    final t = Tpv(s);
    supa.faltan.add('cuentas_bolsas');
    supa.faltan.add('cuentas_bolsas_mov');
    // PC guarda un día y respalda; faltan las tablas nuevas pero lo demás sí sube.
    await Db.guardarDia({'fecha': '2026-12-20', 'b100': 50});
    expect(await t.respaldar(), contains('cuentas_v5.sql'));
    expect(supa.tablas['cuentas_dias']!.length, 1);
    supa.faltan.clear();
    // Celular sin internet: captura y guarda en Comida
    await equipo('cel');
    await Db.guardarDia({'fecha': '2026-12-20', 'b100': 50});
    await Db.guardarNombre('9610000001', 'Mary');
    await Db.guardarBolsaMov({'fecha': '2026-12-20', 'bolsa': 'comida', 'tipo': 'guardar', 'importe': 200, 'de_banca': 1});
    final deCel = banca(await Db.dia('2026-12-20'));
    await equipo('a');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await t.respaldar(); // la PC respalda DESPUÉS de lo capturado en el celular
    await equipo('cel');
    await t.respaldar(); // y hasta ahora sube el celular
    await equipo('a');
    await t.respaldar();
    expect((await Db.raw.query('nombres')).single['nombre'], 'Mary');
    expect(n((await Db.bolsas()).single['saldo']), 200);
    expect(banca(await Db.dia('2026-12-20')), deCel);
    expect((await t.respaldar()), contains('0 subidos, 0 bajados'));
    await supa.srv.close(force: true);
  });

  test('más de 1000 artículos: no se pierden ni se repiten entre páginas', () async {
    final supa = SupaFalso();
    await s.set('sbUrl', await supa.abrir());
    await s.set('sbKey', 'k');
    supa.tablas['v_articulos_dia'] = {
      for (var i = 0; i < 2500; i++) '$i': {'dia': '2026-12-${20 + i % 2}', 'articulo': 'A$i', 'descripcion': 'x', 'cantidad': 1, 'total': 2}
    };
    expect(await Tpv(s).articulos(DateTime(2026, 12, 20), DateTime(2026, 12, 22)), 2500);
    expect(supa.ordenes.every((o) => o.endsWith('dia,articulo')), isTrue);
    await supa.srv.close(force: true);
  });

  test('cambiar el nombre de un cliente no borra sus notas', () async {
    await Db.raw.insert('nombres', {'telefono': '9610000002', 'nombre': 'RECARGA TELCEL', 'notas': 'fía los lunes', 'deleted': 0});
    await Db.guardarNombre('9610000002', 'Doña Mary');
    expect((await Db.raw.query('nombres')).single, containsPair('notas', 'fía los lunes'));
  });

  test('fotos de Google Drive: copia nuevas y cambiadas, respeta lo demás', () async {
    final cl = Directory('${tmp.path}/g/Mi unidad/${FotosDrive.nombre}/Clientes')..createSync(recursive: true);
    List<int> jpg(int v) => [0xFF, 0xD8, ...List.filled(300, v)];
    File drive(String t) => File('${cl.path}/$t.jpg');
    File app(String t) => File('${Db.dirFotos}/$t.jpg');
    final b = ['${tmp.path}/g'];
    drive('9610000001').writeAsBytesSync(jpg(1));
    drive('9610000002').writeAsBytesSync([1, 2, 3]); // a medio bajar
    File('${cl.path}/desktop.ini').writeAsStringSync('x');
    expect(await FotosDrive.traer(s, bases: b), 1);
    expect(app('9610000001').readAsBytesSync(), jpg(1));
    expect(await FotosDrive.traer(s, bases: b), 0);
    drive('9610000002').writeAsBytesSync(jpg(2)); // terminó de bajar
    drive('9610000001').writeAsBytesSync([...jpg(9), 9]); // INU la cambió en Drive
    expect(await FotosDrive.traer(s, bases: b), 2);
    expect(app('9610000001').readAsBytesSync().length, 303);
    // Ya había una en la app más nueva que la de Drive: no se pisa
    app('9610000003').writeAsBytesSync(jpg(5));
    drive('9610000003').writeAsBytesSync(jpg(6));
    drive('9610000003').setLastModifiedSync(DateTime(2026, 1, 1));
    expect(await FotosDrive.traer(s, bases: b), 0);
    expect(app('9610000003').readAsBytesSync(), jpg(5));
    drive('9610000001').deleteSync(); // borrada en Drive: aquí se queda
    await FotosDrive.traer(s, bases: b);
    expect(app('9610000001').existsSync(), isTrue);
    expect(await FotosDrive.traer(s, bases: ['${tmp.path}/nohay']), 0);
    await s.set('fotosDrive', false);
    drive('9610000004').writeAsBytesSync(jpg(4));
    expect(await FotosDrive.traer(s, bases: b), 0);
  });

  test('el SQL de la app es igual a los archivos de supabase', () {
    final app = File('lib/modules/tpvdark/sql.dart').readAsStringSync();
    expect(app.contains(File('supabase/cuentas_v5.sql').readAsStringSync().trim()), isTrue);
  });
}
