import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart' show FileImage;
import 'package:path/path.dart' as p;

import 'db.dart';
import 'settings.dart';

/// Fotos de clientes que el Vigilante deja en Google Drive:
/// `Mi unidad\Fotos recargas CuentasDark\Clientes\<teléfono>.jpg`.
/// Solo en la PC (con Drive para escritorio); de ahí pasan al celular con el respaldo (cuentas_fotos).
/// Si cambias una foto en esa carpeta, gana la tuya.
class FotosDrive {
  static const nombre = 'Fotos recargas CuentasDark';

  /// Carpeta de las fotos, o null si no hay Drive en este equipo.
  static Directory? carpeta(Settings s, {List<String>? bases}) {
    if (!Db.esEscritorio) return null;
    if (s.fotosDriveCarpeta.isNotEmpty) {
      // Se acepta la carpeta principal o directamente la de Clientes.
      final d = Directory(s.fotosDriveCarpeta);
      final c = Directory(p.join(d.path, 'Clientes'));
      return c.existsSync() ? c : (d.existsSync() ? d : null);
    }
    final casa = Platform.environment['USERPROFILE'] ?? '';
    bases ??= [
      if (Platform.isWindows) for (final l in 'GHIJKLMNOPQRSTUVWXYEFD'.split('')) '$l:\\',
      if (casa.isNotEmpty) ...[casa, p.join(casa, 'Google Drive')],
    ];
    for (final b in bases) {
      for (final m in ['Mi unidad', 'My Drive']) {
        final d = Directory(p.join(b, m, nombre, 'Clientes'));
        try {
          if (d.existsSync()) return d;
        } on FileSystemException {
          continue; // unidad sin disco (lector vacío)
        }
      }
    }
    return null;
  }

  /// La imagen se queda en memoria: al cambiar el archivo hay que olvidarla para ver la nueva.
  static void olvidar(File f) => FileImage(File(f.path)).evict();

  static var _trayendo = false;

  /// Copia a la carpeta de la app las fotos nuevas o cambiadas en Drive. Devuelve cuántas.
  static Future<int> traer(Settings s, {List<String>? bases}) async {
    if (!s.fotosDrive || _trayendo || Db.dirFotos.isEmpty) return 0;
    _trayendo = true;
    var nuevas = 0;
    try {
      final dir = carpeta(s, bases: bases);
      if (dir == null) return 0;
      final vistas = (jsonDecode(await Db.kv('fotosDriveVistas') ?? '{}') as Map).cast<String, String>();
      await for (final f in dir.list()) {
        if (f is! File || !RegExp(r'^\d{10}\.jpe?g$', caseSensitive: false).hasMatch(p.basename(f.path))) continue;
        final tel = p.basenameWithoutExtension(f.path);
        try {
          final st = f.statSync();
          final firma = '${st.modified.millisecondsSinceEpoch}|${st.size}';
          if (vistas[tel] == firma) continue;
          final datos = await f.readAsBytes();
          if (datos.length < 100 || datos[0] != 0xFF || datos[1] != 0xD8) continue; // a medio bajar o no es foto
          final local = File(p.join(Db.dirFotos, '$tel.jpg'));
          final igual = local.existsSync() && _iguales(await local.readAsBytes(), datos);
          final gana = !local.existsSync() || vistas.containsKey(tel) || st.modified.isAfter(local.lastModifiedSync());
          if (!igual && gana) {
            await local.parent.create(recursive: true);
            final tmp = File('${local.path}.tmp');
            await tmp.writeAsBytes(datos, flush: true);
            await tmp.rename(local.path);
            await local.setLastModified(DateTime.now()); // así el respaldo la sube
            olvidar(local);
            nuevas++;
          }
          vistas[tel] = firma;
        } on FileSystemException {
          continue; // Drive la está usando: se intenta la próxima vez
        }
      }
      await Db.setKv('fotosDriveVistas', jsonEncode(vistas));
      await Db.setKv('fotosDriveUltima', DateTime.now().toString().substring(0, 16));
    } on FileSystemException {
      return nuevas; // Drive cerrado o sin conexión
    } finally {
      _trayendo = false;
    }
    return nuevas;
  }

  static bool _iguales(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
