import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show sqfliteFfiInit, databaseFactoryFfi;

import 'calc.dart';
export 'calc.dart' show Rec;

/// Columnas de un día de Control Ciber.
const camposDia = [
  'b20', 'b50', 'b100', 'b200', 'b500', 'b1000', 'billetes', 'sencillo', 'caja', 'ingresos', 'ingresos_txt',
  'gastos', 'gastos_txt', 'pagos', 'pagos_txt', 'gasto_banca', 'gasto_banca_txt', 'cambio', 'sen_a_bil',
  'bil_a_sen', 'otros_ingresos', 'otros_ingresos_txt', 'total_pdv', 'recargas', 'saldo', 'notas',
  'venta', 'banca', 'sencillo_total', 'banca_en_caja', 'recogido', 'recogido_txt',
];
const _textos = {'ingresos_txt', 'gastos_txt', 'pagos_txt', 'gasto_banca_txt', 'otros_ingresos_txt', 'notas', 'recogido_txt'};

/// Tablas que se respaldan en Supabase (allá se llaman `cuentas_<tabla>`).
const tablasRespaldo = {
  'dias': 'fecha', 'recargas': 'clave', 'nombres': 'telefono', 'abonos': 'id',
  'bolsas': 'id', 'bolsas_mov': 'id', // al final: si falta cuentas_v5.sql, lo demás sí se respalda
};

/// Base de datos en el teléfono (funciona sin internet).
/// Cada fila lleva `updated_at` (ms) y `synced` = 0 cuando falta subirla al respaldo.
class Db {
  Db._();
  static late Database _db;
  static Database get raw => _db;

  /// Carpeta de la base: en Android la de siempre; en Windows %APPDATA%\\CuentasDark
  /// (la carpeta de instalación no se puede escribir y así sobrevive a las actualizaciones).
  static Future<String> carpeta() async {
    if (!esEscritorio) return getDatabasesPath();
    final base = Platform.environment['APPDATA'] ?? Platform.environment['HOME'] ?? '.';
    final dir = Directory(p.join(base, 'CuentasDark'));
    await dir.create(recursive: true);
    return dir.path;
  }

  /// Fotos de clientes (`<teléfono>.jpg`): las deja el Vigilante en la PC y el respaldo las pasa al celular.
  static String dirFotos = '';

  static bool get esEscritorio => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  static Future<void> open({String? ruta}) async {
    if (esEscritorio) {
      // En la PC sqflite no trae SQLite: se usa la versión FFI (sqlite3.dll va dentro del instalador).
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    dirFotos = p.join(ruta == null ? await carpeta() : p.dirname(ruta), 'fotos');
    _db = await openDatabase(
      ruta ?? p.join(await carpeta(), 'cuentasdark.db'),
      version: 5,
      onCreate: (db, v) async {
        for (final s in _schema) {
          await db.execute(s);
        }
        await _crearBolsas(db);
      },
      onUpgrade: (db, de, a) async {
        if (de < 2) await db.execute('ALTER TABLE dias ADD COLUMN banca_en_caja REAL');
        if (de < 3) {
          await db.execute('ALTER TABLE dias ADD COLUMN recogido REAL');
          await db.execute('ALTER TABLE dias ADD COLUMN recogido_txt TEXT');
          await db.execute(_tpvMov);
        } else if (de < 4) {
          await db.execute('ALTER TABLE tpv_mov ADD COLUMN fecha TEXT');
          await db.execute('ALTER TABLE tpv_mov ADD COLUMN usuario TEXT');
        }
        if (de < 5) await _crearBolsas(db);
      },
    );
  }

  static const _sync = 'updated_at INTEGER, synced INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0';

  /// Movimientos de caja de TPVDark (vista v_cuentas_dark_movimientos), para llenar el día solo.
  static const _tpvMov = 'CREATE TABLE tpv_mov(uuid TEXT PRIMARY KEY, dia TEXT, tipo TEXT, categoria TEXT, '
      'concepto TEXT, importe REAL, empleado TEXT, fecha TEXT, usuario TEXT)';

  /// Otras cuentas donde se guarda dinero aparte de Banca (Comida…) y sus movimientos.
  /// tipo: 'guardar' suma, 'sacar' resta. de_banca=1: el dinero salió de (o regresó a) Banca.
  /// "Comida" nace igual en todos los equipos (mismo id, updated_at=1), así no se duplica al respaldar.
  static Future<void> _crearBolsas(Database db) async {
    await db.execute('CREATE TABLE bolsas(id TEXT PRIMARY KEY, nombre TEXT, orden INTEGER, $_sync)');
    await db.execute('CREATE TABLE bolsas_mov(id TEXT PRIMARY KEY, fecha TEXT, bolsa TEXT, tipo TEXT, importe REAL, '
        'de_banca INTEGER, concepto TEXT, creado INTEGER, $_sync)');
    await db.execute('CREATE INDEX ix_bmov_fecha ON bolsas_mov(fecha)');
    await db.insert('bolsas', {'id': 'comida', 'nombre': 'Comida', 'orden': 0, 'updated_at': 1, 'synced': 1});
  }

  static final _schema = [
    'CREATE TABLE dias(fecha TEXT PRIMARY KEY, '
        '${camposDia.map((c) => '$c ${_textos.contains(c) ? 'TEXT' : 'REAL'}').join(', ')}, '
        'calc INTEGER DEFAULT 1, $_sync)',
    'CREATE TABLE recargas(clave TEXT PRIMARY KEY, fecha TEXT, compania TEXT, telefono TEXT, monto REAL, '
        'folio TEXT, producto TEXT, proveedor TEXT, origen TEXT, $_sync)',
    'CREATE INDEX ix_rec_fecha ON recargas(fecha)',
    'CREATE INDEX ix_rec_tel ON recargas(telefono)',
    'CREATE TABLE nombres(telefono TEXT PRIMARY KEY, nombre TEXT, notas TEXT, $_sync)',
    'CREATE TABLE abonos(id TEXT PRIMARY KEY, fecha TEXT, monto REAL, proveedor TEXT, notas TEXT, $_sync)',
    'CREATE TABLE art_dia(fecha TEXT, articulo TEXT, descripcion TEXT, cantidad REAL, total REAL, '
        'PRIMARY KEY(fecha, articulo))',
    'CREATE INDEX ix_art_art ON art_dia(articulo)',
    'CREATE TABLE tpv_dia(fecha TEXT PRIMARY KEY, ventas REAL, tickets INTEGER, actualizado INTEGER)',
    'CREATE TABLE kv(k TEXT PRIMARY KEY, v TEXT)',
    _tpvMov,
  ];

  static int get now => DateTime.now().millisecondsSinceEpoch;

  static final _rnd = Random.secure();
  static String newId() {
    final b = List<int>.generate(16, (_) => _rnd.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  static Future<String?> kv(String k) async {
    final r = await _db.query('kv', where: 'k=?', whereArgs: [k]);
    return r.isEmpty ? null : r.first['v'] as String?;
  }

  static Future<void> setKv(String k, String v) =>
      _db.insert('kv', {'k': k, 'v': v}, conflictAlgorithm: ConflictAlgorithm.replace);

  // ---------------- Histórico de los Excel ----------------
  /// Carga una sola vez assets/historico.json.gz (Control Ciber + TAEPOCKET/RECARGAS unidos).
  static Future<String?> importarHistorico() async {
    if (await kv('historico') != null) return null;
    final gz = await rootBundle.load('assets/historico.json.gz');
    final data = jsonDecode(utf8.decode(gzip.decode(gz.buffer.asUint8List()))) as Map<String, dynamic>;
    return importarJson(data, marca: true);
  }

  /// El histórico de los Excel es igual en todos los equipos (viene dentro de la app), así que entra como
  /// "ya respaldado" y con `updated_at` = 1: nunca se sube y cualquier cambio hecho en otro equipo
  /// (celular o PC) que ya esté en Supabase le gana al bajar. Antes entraba con la hora de instalación y una
  /// instalación nueva (p. ej. en la PC) subía todo el Excel otra vez encima de las correcciones del celular.
  static Future<String> importarJson(Map<String, dynamic> data, {bool marca = false}) async {
    const t = 1;
    final dias = (data['dias'] as List).cast<Map<String, dynamic>>();
    final rec = (data['recargas'] as List).cast<Map<String, dynamic>>();
    final ab = (data['abonos'] as List).cast<Map<String, dynamic>>();
    final nom = (data['nombres'] as List).cast<Map<String, dynamic>>();
    await _db.transaction((tx) async {
      var b = tx.batch();
      for (final d in dias) {
        final row = <String, Object?>{'fecha': d['fecha'], 'calc': 0, 'updated_at': t, 'synced': 1};
        for (final c in camposDia) {
          if (d[c] != null) row[c] = d[c];
        }
        b.insert('dias', row, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final r in rec) {
        b.insert('recargas', {...r, 'clave': claveRecarga(r), 'origen': 'excel', 'updated_at': t, 'synced': 1},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final a in ab) {
        b.insert('abonos', {...a, 'id': '${a['proveedor']}|${a['fecha']}|${a['monto']}', 'updated_at': t, 'synced': 1},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final x in nom) {
        b.insert('nombres', {...x, 'updated_at': t, 'synced': 1}, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await b.commit(noResult: true);
      if (marca) await tx.insert('kv', {'k': 'historico', 'v': '$now'}, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    return 'Histórico cargado: ${dias.length} días, ${rec.length} recargas, ${nom.length} nombres.';
  }

  // ---------------- Días ----------------
  static Future<Rec?> dia(String fecha) async {
    final r = await _db.query('dias', where: 'fecha=? AND deleted=0', whereArgs: [fecha]);
    return r.isEmpty ? null : r.first;
  }

  static Future<Rec?> diaAnterior(String fecha) async {
    final r = await _db.query('dias', where: 'fecha<? AND deleted=0', whereArgs: [fecha], orderBy: 'fecha DESC', limit: 1);
    return r.isEmpty ? null : r.first;
  }

  static Future<List<Rec>> dias(String desde, String hasta) =>
      _db.query('dias', where: 'fecha>=? AND fecha<? AND deleted=0', whereArgs: [desde, hasta], orderBy: 'fecha');

  /// Guarda un día calculándolo con el día anterior y recalcula los siguientes días
  /// capturados en la app (los del Excel se quedan con su valor).
  static Future<void> guardarDia(Rec d) async {
    final fecha = d['fecha'] as String;
    final ayer = await diaAnterior(fecha);
    final actual = calcular(d, ayer, aCuentas: await aCuentas(ayer?['fecha'] as String?, fecha))..['calc'] = 1;
    await _escribirDia(actual);
    await _recalcular(actual, await _db.query('dias', where: 'fecha>? AND deleted=0', whereArgs: [fecha], orderBy: 'fecha'));
  }

  /// Recalcula en cadena los días capturados en la app. Solo escribe los que cambian, para no pisar
  /// con fecha nueva un día que otro equipo corrigió.
  static Future<void> _recalcular(Rec? ayer, List<Rec> siguientes) async {
    for (final s in siguientes) {
      if (s['calc'] != 1) break;
      final r = calcular(s, ayer, aCuentas: await aCuentas(ayer?['fecha'] as String?, s['fecha'] as String));
      if (['venta', 'banca', 'sencillo_total'].any((k) => (n(r[k]) - n(s[k])).abs() > 0.004)) await _escribirDia(r);
      ayer = r;
    }
  }

  // ---------------- Otras cuentas (Comida…) ----------------
  static const _signo = "CASE tipo WHEN 'guardar' THEN importe ELSE -importe END";

  /// Lo que se pasó de Banca a otras cuentas (menos lo que regresó) después de [despues] y hasta [hasta].
  static Future<double> aCuentas(String? despues, String hasta) async => despues == null
      ? 0
      : n((await _db.rawQuery(
              'SELECT SUM($_signo) t FROM bolsas_mov WHERE deleted=0 AND de_banca=1 AND fecha>? AND fecha<=?',
              [despues, hasta]))
          .first['t']);

  /// Cuentas con su saldo.
  static Future<List<Rec>> bolsas() => _db.rawQuery(
      'SELECT b.*, IFNULL((SELECT SUM($_signo) FROM bolsas_mov m WHERE m.bolsa=b.id AND m.deleted=0),0) saldo '
      'FROM bolsas b WHERE b.deleted=0 ORDER BY b.orden, b.nombre');

  static Future<List<Rec>> bolsasMov({String? bolsa, int limite = 300}) => _db.query('bolsas_mov',
      where: 'deleted=0${bolsa == null ? '' : ' AND bolsa=?'}', whereArgs: [?bolsa], orderBy: 'fecha DESC, creado DESC', limit: limite);

  /// Banca de hoy: la del último día capturado menos lo que se pasó después a otras cuentas.
  static Future<(double, String?)> bancaActual() async {
    final u = await diaAnterior('9999');
    if (u == null) return (0.0, null);
    final f = u['fecha'] as String;
    return (n(u['banca']) - await aCuentas(f, '9999'), f);
  }

  static Future<void> guardarBolsa(String nombre, {String? id}) async {
    final x = {'nombre': nombre, 'updated_at': now, 'synced': 0, 'deleted': 0};
    if (id != null) {
      await _db.update('bolsas', x, where: 'id=?', whereArgs: [id]);
    } else {
      await _db.insert('bolsas', {...x, 'id': newId(), 'orden': 1});
    }
  }

  static Future<void> borrarBolsa(String id) =>
      _db.update('bolsas', {'deleted': 1, 'updated_at': now, 'synced': 0}, where: 'id=?', whereArgs: [id]);

  /// Guarda (o corrige, si trae `id`) un movimiento y ajusta la Banca de los días ya capturados.
  /// Devuelve un mensaje si no se puede.
  static Future<String?> guardarBolsaMov(Rec m) async {
    if (n(m['importe']) <= 0) return 'Pon una cantidad mayor a cero.';
    final id = m['id'] as String?;
    final viejo = id == null ? null : (await _db.query('bolsas_mov', where: 'id=?', whereArgs: [id])).firstOrNull;
    for (final x in [m, ?viejo]) {
      final f = x['fecha'] as String;
      if (n(x['de_banca']) != 1) continue;
      final d = await _db.query('dias', where: 'fecha>=? AND deleted=0', whereArgs: [f], orderBy: 'fecha', limit: 1);
      if (d.isNotEmpty && d.first['calc'] != 1) return 'Ese día viene del Excel y ya está cerrado: usa una fecha más reciente.';
    }
    await _db.insert(
        'bolsas_mov',
        {
          'id': id ?? newId(), 'fecha': m['fecha'], 'bolsa': m['bolsa'], 'tipo': m['tipo'], 'importe': n(m['importe']),
          'de_banca': n(m['de_banca']).toInt(), 'concepto': m['concepto'], 'creado': viejo?['creado'] ?? now,
          'updated_at': now, 'synced': 0, 'deleted': n(m['deleted']).toInt(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
    final fechas = [m['fecha'] as String, if (viejo != null) viejo['fecha'] as String]..sort();
    await recalcularDesde(fechas.first);
    return null;
  }

  static Future<void> recalcularDesde(String fecha) async => _recalcular(await diaAnterior(fecha),
      await _db.query('dias', where: 'fecha>=? AND deleted=0', whereArgs: [fecha], orderBy: 'fecha'));

  static Future<void> _escribirDia(Rec d) async {
    final row = <String, Object?>{'fecha': d['fecha'], 'calc': d['calc'] ?? 1, 'updated_at': now, 'synced': 0, 'deleted': 0};
    for (final c in camposDia) {
      row[c] = d[c];
    }
    await _db.insert('dias', row, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---------------- Recargas ----------------
  /// Guarda recargas nuevas. Las repetidas se ignoran aunque vengan de otro lado (Excel, TAE Pocket,
  /// caja de TPVDark, pegado): mismo número, mismo monto (±cargo) y a menos de [minutosDuplicado] minutos.
  /// Dos recargas con folio distinto sí son distintas (el cliente recargó dos veces).
  /// Devuelve cuántas eran nuevas.
  static Future<int> guardarRecargas(List<Rec> lista, String origen) async {
    var nuevas = 0;
    await _db.transaction((tx) async {
      for (final r in lista) {
        final previa = await _gemela(tx, r);
        if (previa != null) {
          // Si la que ya estaba no tenía folio (caja/manual) y la nueva sí, se queda la de TAE Pocket.
          if (_folio(previa).isEmpty && _folio(r).isNotEmpty) {
            await tx.update('recargas', {'deleted': 1, 'origen': 'duplicado', 'synced': 0, 'updated_at': now},
                where: 'clave=?', whereArgs: [previa['clave']]);
          } else {
            continue;
          }
        }
        final id = await tx.insert(
            'recargas', {...r, 'clave': claveRecarga(r), 'origen': origen, 'updated_at': now, 'synced': 0, 'deleted': 0},
            conflictAlgorithm: ConflictAlgorithm.ignore);
        if (id > 0) nuevas++;
      }
    });
    return nuevas;
  }

  static const minutosDuplicado = 20;
  static String _folio(Rec r) => '${r['folio'] ?? ''}'.trim().startsWith('MANUAL') ? '' : '${r['folio'] ?? ''}'.trim();

  static Future<Rec?> _gemela(DatabaseExecutor tx, Rec r) async {
    final f = leerFecha('${r['fecha']}');
    if (f == null) return null;
    final c = await tx.query('recargas',
        where: 'deleted=0 AND telefono=? AND ABS(monto-?)<=1.0 AND fecha>=? AND fecha<=?',
        whereArgs: [
          r['telefono'], n(r['monto']),
          fechaHora(f.subtract(const Duration(minutes: minutosDuplicado))),
          fechaHora(f.add(const Duration(minutes: minutosDuplicado))),
        ]);
    for (final x in c) {
      if (x['clave'] == claveRecarga(r)) return x;
      if (esMisma(x, r)) return x;
    }
    return null;
  }

  /// ¿Son la misma recarga? (ya se sabe que es el mismo número, monto ±1 y a menos de 20 min)
  /// - Mismo folio, o casi al mismo minuto (±2 min): sí, aunque el folio se haya leído distinto.
  /// - Una sin folio (caja de TPVDark, manual): sí.
  /// - Folios distintos y varios minutos de diferencia: no, el cliente recargó dos veces.
  static bool esMisma(Rec a, Rec b) {
    final fa = _folio(a), fb = _folio(b);
    if (fa.isNotEmpty && fa == fb) return true;
    final ta = leerFecha('${a['fecha']}'), tb = leerFecha('${b['fecha']}');
    if (ta != null && tb != null && ta.difference(tb).inMinutes.abs() <= 2) return true;
    if (fa.isEmpty && fb.isEmpty) return a['origen'] != 'excel' || b['origen'] != 'excel';
    return fa.isEmpty || fb.isEmpty;
  }

  /// Vigilante: busca recargas repetidas que ya estén guardadas y las quita (quedan marcadas como
  /// "duplicado" y se pueden restaurar). Devuelve cuántas quitó.
  static Future<int> limpiarDuplicados() async {
    final todas = await _db.query('recargas', where: 'deleted=0', orderBy: 'telefono, fecha');
    var quitadas = 0;
    final b = _db.batch();
    for (var i = 0; i < todas.length; i++) {
      final a = todas[i];
      final fa = leerFecha('${a['fecha']}');
      if (fa == null) continue;
      for (var j = i + 1; j < todas.length; j++) {
        final x = todas[j];
        if (x['telefono'] != a['telefono']) break;
        final fx = leerFecha('${x['fecha']}');
        if (fx == null || fx.difference(fa).inMinutes > minutosDuplicado) break;
        if ((n(x['monto']) - n(a['monto'])).abs() > 1) continue;
        if (!esMisma(a, x)) continue;
        // Una que el usuario restauró a mano no se vuelve a quitar (en este equipo ni en otro).
        if (a['origen'] == 'restaurada' || x['origen'] == 'restaurada') continue;
        // Se queda la que tiene folio; si las dos tienen o ninguna, la primera.
        final quitar = _folio(a).isEmpty && _folio(x).isNotEmpty ? a : x;
        b.update('recargas', {'deleted': 1, 'origen': 'duplicado', 'synced': 0, 'updated_at': now},
            where: 'clave=?', whereArgs: [quitar['clave']]);
        quitadas++;
        if (identical(quitar, a)) break;
      }
    }
    await b.commit(noResult: true);
    return quitadas;
  }

  static Future<void> restaurarRecarga(String clave) => _db.update(
      'recargas', {'deleted': 0, 'origen': 'restaurada', 'synced': 0, 'updated_at': now},
      where: 'clave=?', whereArgs: [clave]);

  static Future<List<Rec>> recargas(String desde, String hasta, {String? tel}) => _db.rawQuery(
      'SELECT r.*, n.nombre FROM recargas r LEFT JOIN nombres n ON n.telefono=r.telefono AND n.deleted=0 '
      'WHERE r.deleted=0 AND r.fecha>=? AND r.fecha<? ${tel != null ? 'AND r.telefono=?' : ''} ORDER BY r.fecha DESC',
      [desde, hasta, ?tel]);

  /// Monto y número de recargas por día (para la cuenta del día y las gráficas).
  static Future<Map<String, (double, int)>> recargasPorDia(String desde, String hasta) async {
    final r = await _db.rawQuery(
        'SELECT substr(fecha,1,10) f, SUM(monto) m, COUNT(*) c FROM recargas WHERE deleted=0 AND fecha>=? AND fecha<? GROUP BY f',
        [desde, hasta]);
    return {for (final x in r) x['f'] as String: (n(x['m']), (x['c'] as int?) ?? 0)};
  }

  static Future<void> guardarNombre(String tel, String nombre) async {
    final x = {'nombre': nombre, 'updated_at': now, 'synced': 0, 'deleted': nombre.isEmpty ? 1 : 0};
    // Se actualiza en vez de reemplazar: así no se borran las notas del cliente.
    if (await _db.update('nombres', x, where: 'telefono=?', whereArgs: [tel]) == 0) {
      await _db.insert('nombres', {...x, 'telefono': tel});
    }
  }

  static Future<void> borrarRecarga(String clave) =>
      _db.update('recargas', {'deleted': 1, 'synced': 0, 'updated_at': now}, where: 'clave=?', whereArgs: [clave]);
}
