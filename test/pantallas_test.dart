import 'dart:io';
import 'dart:ui' as ui;

import 'package:cuentasdark/core/calc.dart';
import 'package:cuentasdark/core/db.dart';
import 'package:cuentasdark/core/fotos.dart';
import 'package:cuentasdark/core/settings.dart';
import 'package:cuentasdark/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Recorrido de un empleado novato por la app completa, en teléfono y en PC.
/// Con `CAPTURAS=<carpeta>` guarda una imagen de cada pantalla.
void main() {
  final cap = Platform.environment['CAPTURAS'];
  late Directory tmp;
  final clave = GlobalKey();

  Future<void> espera(WidgetTester t, [int veces = 12]) async {
    for (var i = 0; i < veces; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  /// Espera a que se cumpla [listo] (una PC lenta, como la que arma el instalador, tarda más); máximo 20 s.
  Future<void> hasta(WidgetTester t, Future<bool> Function() listo) async {
    final reloj = Stopwatch()..start();
    while (!(await t.runAsync(listo))! && reloj.elapsed.inSeconds < 20) {
      await espera(t, 2);
    }
    await espera(t, 6); // que termine la animación
  }

  Future<void> ver(WidgetTester t, Finder f) => hasta(t, () async => f.evaluate().isNotEmpty);
  Future<void> cerrado(WidgetTester t) => hasta(t, () async => find.byType(AlertDialog).evaluate().isEmpty);

  for (final (nom, ancho, alto) in [('telefono', 360.0, 800.0), ('pc', 1366.0, 768.0)]) {
    testWidgets('recorrido en $nom', (t) async {
      t.view.physicalSize = Size(ancho * 2, alto * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final s = Settings();
      await t.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        tmp = Directory.systemTemp.createTempSync('cdp_');
        await s.load();
        await initializeDateFormatting('es');
        await Db.open(ruta: '${tmp.path}/x.db');
        await Db.setKv('historico', '1');
        final base = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
        for (final (fam, arch) in [('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']), ('MaterialIcons', ['MaterialIcons-Regular.otf'])]) {
          final l = FontLoader(fam);
          for (final a in arch) {
            if (File('$base/$a').existsSync()) l.addFont(File('$base/$a').readAsBytes().then((b) => ByteData.sublistView(b)));
          }
          await l.load();
        }
        final hoy = DateTime.now();
        for (var i = 6; i > 0; i--) {
          await Db.guardarDia({
            'fecha': iso(hoy.subtract(Duration(days: i))), 'b500': 2, 'b200': 5, 'b100': 9, 'b50': 10, 'sencillo': 420.0, 'caja': 300.0,
            'cambio': 500.0, 'gastos_txt': '250 comida, 40 tortilla', 'pagos_txt': '650 coca', 'total_pdv': 3100.0 + i * 10, 'recargas': 300.0});
        }
        await Db.guardarNombre('9611234567', 'Doña María del Carmen Hernández López');
        for (var i = 0; i < 12; i++) {
          await Db.guardarRecargas([{'fecha': '${iso(hoy)} ${(8 + i).toString().padLeft(2, '0')}:10', 'compania': i.isEven ? 'TELCEL' : 'AT&T',
            'telefono': '96112345${(67 + i % 5)}', 'monto': 50.0 + i * 10, 'folio': 'F$i', 'proveedor': 'TAEPOCKET'}], 'tae');
        }
        final cl = Directory('${tmp.path}/Mi unidad/${FotosDrive.nombre}/Clientes')..createSync(recursive: true);
        final foto = Platform.environment['FOTO'];
        if (foto != null) File(foto).copySync('${cl.path}/9611234567.jpg');
        await s.set('fotosDriveCarpeta', cl.parent.path);
      });

      Future<void> foto(String n) async {
        if (cap == null) return;
        await espera(t, 3);
        await t.runAsync(() async {
          final img = await (clave.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
          final b = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$cap/${nom}_$n.png')..createSync(recursive: true)..writeAsBytesSync(b!.buffer.asUint8List());
        });
      }

      await t.pumpWidget(RepaintBoundary(key: clave, child: ChangeNotifierProvider.value(value: s, child: const App())));
      await ver(t, find.textContaining('Comida \$0'));
      await foto('1_cuentas');
      expect(find.textContaining('Comida \$0'), findsOneWidget);

      // Guardar dinero en Comida
      final antes = (await t.runAsync(Db.bancaActual))!.$1;
      await t.tap(find.textContaining('Comida \$0'));
      await ver(t, find.text('Guardar dinero'));
      await t.tap(find.text('Guardar dinero'));
      await ver(t, find.byType(AlertDialog));
      await t.enterText(find.byType(TextField).first, '99999999');
      await espera(t, 2);
      expect(find.textContaining('Es más de lo que hay en Banca'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, '500');
      await t.enterText(find.byType(TextField).last, 'comida de la semana');
      await espera(t, 2);
      await foto('2_guardar');
      final boton = find.widgetWithText(FilledButton, 'Guardar');
      await t.tap(boton);
      await t.tap(boton, warnIfMissed: false); // doble toque
      await cerrado(t);
      expect((await t.runAsync(Db.bolsasMov))!.length, 1);
      expect((await t.runAsync(Db.bancaActual))!.$1, antes - 500);
      // Otra cuenta y un gasto de Comida
      await t.tap(find.text('Cuenta'));
      await ver(t, find.byType(AlertDialog));
      await t.enterText(find.byType(TextField).last, 'Renta del local');
      await t.tap(find.text('Guardar').last);
      await cerrado(t);
      await ver(t, find.text('Renta del local'));
      await t.tap(find.text('Sacar').first);
      await ver(t, find.byType(AlertDialog));
      await t.enterText(find.byType(TextField).first, '120');
      await espera(t, 2);
      await t.tap(find.widgetWithText(FilledButton, 'Sacar'));
      await cerrado(t);
      expect(n((await t.runAsync(Db.bolsas))!.firstWhere((c) => c['id'] == 'comida')['saldo']), 380);
      // Quitar una cuenta que tiene dinero no se puede
      await t.tap(find.byType(PopupMenuButton<String>).first);
      await ver(t, find.text('Quitar cuenta'));
      await t.tap(find.text('Quitar cuenta'));
      await espera(t);
      expect((await t.runAsync(Db.bolsas))!.length, 2);
      await espera(t, 90); // se quitan los avisos
      await foto('3_otras_cuentas');
      await t.tap(find.byType(BackButton).last);
      await espera(t);

      // Capturar hoy: escribir, salir sin querer, y guardar con doble toque
      await t.tap(find.text('Capturar hoy'));
      await ver(t, find.text('Billetes de hoy'));
      await foto('4_dia');
      expect(find.textContaining('Pasado a otras cuentas: \$500'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, '\$100'), '20');
      await espera(t, 2);
      await foto('4_dia');
      await t.binding.handlePopRoute();
      await ver(t, find.byType(AlertDialog));
      expect(find.textContaining('No has guardado este día'), findsOneWidget);
      await foto('5_salir_sin_guardar');
      await t.tap(find.text('Cancelar'));
      await cerrado(t);
      await t.tap(find.text('Guardar'));
      await t.tap(find.byIcon(Icons.save).first, warnIfMissed: false);
      await ver(t, find.text('Capturar hoy'));
      expect(find.text('Capturar hoy'), findsOneWidget); // regresó una sola pantalla
      expect((await t.runAsync(() => Db.dia(iso(DateTime.now()))))!['b100'], 20);
      // Abrir y salir sin cambios no pregunta
      await espera(t, 90);
      await t.tap(find.text('Capturar hoy'));
      await ver(t, find.text('Billetes de hoy'));
      await t.binding.handlePopRoute();
      await ver(t, find.text('Capturar hoy'));
      expect(find.text('Capturar hoy'), findsOneWidget);

      // Los demás módulos abren sin errores
      for (final (m, i) in [('Recargas', 6), ('Clientes', 7), ('Artículos', 8)]) {
        await t.tap(find.text(m).last);
        await espera(t);
        await foto('${i}_${m.toLowerCase().replaceAll('í', 'i')}');
        if (m == 'Clientes') {
          await ver(t, find.textContaining('Doña'));
          await t.tap(find.textContaining('Doña').first);
          await espera(t);
          await foto('7b_cliente');
          await t.tap(find.byType(BackButton).last);
          await espera(t);
        }
      }
      await t.tap(find.text('Más'));
      await espera(t);
      await foto('9_mas');
      for (final m in ['Gráficas', 'Revisión', 'TPVDark', 'Ajustes', 'Otras cuentas']) {
        await t.tap(find.text(m).last);
        await espera(t);
        await foto('9_${m.toLowerCase().replaceAll(' ', '_').replaceAll('á', 'a').replaceAll('ó', 'o')}');
        if (m == 'Ajustes') {
          await t.scrollUntilVisible(find.text('Traer fotos ahora'), 200, scrollable: find.byType(Scrollable).first);
          await foto('9_ajustes_fotos');
        }
        await t.tap(find.byType(BackButton).last);
        await espera(t);
      }
      await t.pumpWidget(const SizedBox());
      await t.runAsync(() => Db.raw.close());
    });
  }
}
