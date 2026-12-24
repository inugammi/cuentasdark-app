import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/calc.dart';
import '../../core/db.dart';
import '../../core/module.dart';
import '../../core/settings.dart';
import '../../core/ui.dart';

/// Otras cuentas donde se guarda dinero aparte de Banca (Comida, renta…).
class BolsasModule extends AppModule {
  @override
  String get id => 'bolsas';
  @override
  String get title => 'Otras cuentas';
  @override
  IconData get icon => Icons.savings;
  @override
  Widget build(BuildContext context) => const BolsasPage();
}

class BolsasPage extends StatefulWidget {
  const BolsasPage({super.key});
  @override
  State<BolsasPage> createState() => _BolsasPageState();
}

class _BolsasPageState extends State<BolsasPage> {
  List<Rec> cuentas = [];
  List<Rec> movs = [];
  double banca = 0;
  String? fechaBanca;
  String? ver; // cuenta de la que se ven los movimientos (null = todas)

  @override
  void initState() {
    super.initState();
    cambiosDatos.addListener(_cargar);
    _cargar();
  }

  @override
  void dispose() {
    cambiosDatos.removeListener(_cargar);
    super.dispose();
  }

  Future<void> _cargar() async {
    final c = await Db.bolsas();
    if (ver != null && !c.any((x) => x['id'] == ver)) ver = null;
    final m = await Db.bolsasMov(bolsa: ver);
    final b = await Db.bancaActual();
    if (!mounted) return;
    setState(() {
      cuentas = c;
      movs = m;
      banca = b.$1;
      fechaBanca = b.$2;
    });
  }

  String _nombre(Object? id) => cuentas.where((x) => x['id'] == id).firstOrNull?['nombre'] as String? ?? 'Cuenta borrada';

  Future<void> _mover(String tipo, String? bolsa, {Rec? mov}) async {
    if (await moverDinero(context, tipo: tipo, bolsa: bolsa, mov: mov)) avisarCambios();
  }

  Future<void> _nueva() async {
    final t = await askText(context, 'Nueva cuenta', hint: 'Ej. Renta, Proveedores');
    if (t == null || t.isEmpty || !mounted) return;
    if (cuentas.any((c) => (c['nombre'] as String).toLowerCase() == t.toLowerCase())) {
      return toast(context, 'Ya hay una cuenta "$t".');
    }
    await Db.guardarBolsa(t);
    avisarCambios();
  }

  Future<void> _opcion(String v, Rec c) async {
    if (v == 'nombre') {
      final t = await askText(context, 'Nombre de la cuenta', initial: c['nombre'] as String);
      if (t == null || t.isEmpty) return;
      await Db.guardarBolsa(t, id: c['id'] as String);
    } else {
      if (n(c['saldo']).abs() >= 0.01) {
        return toast(context, 'Todavía tiene ${money(n(c['saldo']))}. Sácalos primero y luego quita la cuenta.');
      }
      if (!await confirm(context, '¿Quitar la cuenta ${c['nombre']}?', ok: 'Quitar')) return;
      await Db.borrarBolsa(c['id'] as String);
    }
    avisarCambios();
  }

  Future<void> _borrar(Rec m) async {
    if (!await confirm(context, '¿Borrar este movimiento de ${money(n(m['importe']))}?', ok: 'Borrar')) return;
    final e = await Db.guardarBolsaMov({...m, 'deleted': 1});
    if (e != null && mounted) toast(context, e);
    avisarCambios();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final guardado = cuentas.fold(0.0, (a, c) => a + n(c['saldo']));
    return Scaffold(
      appBar: AppBar(title: const Text('Otras cuentas'), actions: [
        TextButton.icon(onPressed: _nueva, icon: const Icon(Icons.add), label: const Text('Cuenta')),
        const SizedBox(width: 8),
      ]),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 40), children: [
            Card(
              color: t.colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Banca', style: t.textTheme.titleMedium),
                  Text(money(banca), style: t.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
                  Text(fechaBanca == null ? 'Todavía no hay días capturados' : 'Según el último día capturado: $fechaBanca'),
                  const SizedBox(height: 8),
                  Text('Guardado en otras cuentas: ${money(guardado)}'),
                  Text('Banca + otras cuentas: ${money(banca + guardado)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                ]),
              ),
            ),
            for (final c in cuentas)
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 4, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(c['id'] == 'comida' ? Icons.restaurant : Icons.savings, color: t.colorScheme.primary),
                      const SizedBox(width: 12),
                      Expanded(child: Text('${c['nombre']}', style: t.textTheme.titleMedium)),
                      Text(money(n(c['saldo'])),
                          style: t.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold, color: n(c['saldo']) < 0 ? t.colorScheme.error : null)),
                      PopupMenuButton<String>(
                        onSelected: (v) => _opcion(v, c),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'nombre', child: Text('Cambiar nombre')),
                          PopupMenuItem(value: 'quitar', child: Text('Quitar cuenta')),
                        ],
                      ),
                    ]),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton.icon(
                          onPressed: () => _mover('guardar', c['id'] as String),
                          icon: const Icon(Icons.add),
                          label: const Text('Guardar dinero')),
                      OutlinedButton.icon(
                          onPressed: () => _mover('sacar', c['id'] as String),
                          icon: const Icon(Icons.remove),
                          label: const Text('Sacar')),
                    ]),
                  ]),
                ),
              ),
            const SectionTitle('Movimientos'),
            if (cuentas.length > 1)
              Wrap(spacing: 8, children: [
                for (final (id, nom) in [(null, 'Todas'), for (final c in cuentas) (c['id'] as String?, '${c['nombre']}')])
                  ChoiceChip(
                      label: Text(nom),
                      selected: ver == id,
                      onSelected: (_) {
                        ver = id;
                        _cargar();
                      }),
              ]),
            if (movs.isEmpty)
              const Empty(Icons.savings, 'Aquí verás lo que guardes y lo que saques.\nToca "Guardar dinero" para empezar.'),
            for (final m in movs)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(m['tipo'] == 'guardar' ? Icons.arrow_downward : Icons.arrow_upward,
                    color: m['tipo'] == 'guardar' ? Colors.green : Colors.orange),
                title: Text([_nombre(m['bolsa']), if ('${m['concepto'] ?? ''}'.isNotEmpty) m['concepto']].join(' · ')),
                subtitle: Text('${DateFormat('EEE d MMM yyyy', 'es').format(DateTime.parse(m['fecha'] as String))} · '
                    '${m['tipo'] == 'guardar' ? (n(m['de_banca']) == 1 ? 'salió de Banca' : 'dinero aparte') : (n(m['de_banca']) == 1 ? 'regresó a Banca' : 'se gastó')}'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('${m['tipo'] == 'guardar' ? '+' : '−'}${money(n(m['importe']))}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  IconButton(tooltip: 'Borrar', icon: const Icon(Icons.delete_outline), onPressed: () => _borrar(m)),
                ]),
                onTap: () => _mover(m['tipo'] as String, m['bolsa'] as String?, mov: m),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Ventana para guardar o sacar dinero de una cuenta (también se abre desde el día). true si se guardó.
Future<bool> moverDinero(BuildContext context, {required String tipo, String? bolsa, String? fecha, Rec? mov}) async {
  final cuentas = await Db.bolsas();
  final banca = (await Db.bancaActual()).$1;
  if (!context.mounted) return false;
  if (cuentas.isEmpty) {
    toast(context, 'Primero agrega una cuenta en Otras cuentas.');
    return false;
  }
  return await showDialog<bool>(
        context: context,
        builder: (_) => _Mover(tipo: tipo, bolsa: bolsa ?? cuentas.first['id'] as String, fecha: fecha, mov: mov, cuentas: cuentas, banca: banca),
      ) ??
      false;
}

class _Mover extends StatefulWidget {
  final String tipo, bolsa;
  final String? fecha;
  final Rec? mov;
  final List<Rec> cuentas;
  final double banca;
  const _Mover({required this.tipo, required this.bolsa, this.fecha, this.mov, required this.cuentas, required this.banca});
  @override
  State<_Mover> createState() => _MoverState();
}

class _MoverState extends State<_Mover> {
  late final monto = TextEditingController(text: widget.mov == null ? '' : _txt(n(widget.mov!['importe'])));
  late final concepto = TextEditingController(text: '${widget.mov?['concepto'] ?? ''}');
  late var bolsa = widget.bolsa;
  late var fecha = DateTime.parse('${widget.mov?['fecha'] ?? widget.fecha ?? iso(DateTime.now())}');
  // Lo normal: se guarda desde Banca y se saca para gastarlo.
  late var deBanca = widget.mov == null ? widget.tipo == 'guardar' : n(widget.mov!['de_banca']) == 1;
  var guardando = false;
  String? error;

  bool get guardar => widget.tipo == 'guardar';
  static String _txt(double v) => v % 1 == 0 ? '${v.toInt()}' : '$v';

  @override
  void dispose() {
    monto.dispose();
    concepto.dispose();
    super.dispose();
  }

  /// Avisa (sin impedirlo) si se pasa de lo que hay.
  String? get _aviso {
    final v = n(monto.text);
    final antes = widget.mov == null ? 0.0 : n(widget.mov!['importe']);
    if (guardar && deBanca && v > widget.banca + (n(widget.mov?['de_banca']) == 1 ? antes : 0)) {
      return 'Es más de lo que hay en Banca (${money(widget.banca)}).';
    }
    final c = widget.cuentas.where((x) => x['id'] == bolsa).firstOrNull;
    if (!guardar && c != null && v > n(c['saldo']) + (widget.mov?['bolsa'] == bolsa ? antes : 0)) {
      return 'Es más de lo que tiene ${c['nombre']} (${money(n(c['saldo']))}).';
    }
    return null;
  }

  Future<void> _ok() async {
    if (guardando) return;
    setState(() => guardando = true);
    final e = await Db.guardarBolsaMov({
      'id': widget.mov?['id'], 'fecha': iso(fecha), 'bolsa': bolsa, 'tipo': widget.tipo, 'importe': n(monto.text),
      'de_banca': deBanca ? 1 : 0, 'concepto': concepto.text.trim(),
    });
    if (!mounted) return;
    if (e != null) {
      setState(() {
        guardando = false;
        error = e;
      });
      return;
    }
    toast(context, guardar ? 'Listo, se guardó.' : 'Listo, se sacó.');
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final aviso = _aviso;
    final esp = const SizedBox(height: 12);
    return AlertDialog(
      title: Text(guardar ? 'Guardar dinero' : 'Sacar dinero'),
      scrollable: true,
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (widget.cuentas.length > 1) ...[
            DropdownButtonFormField<String>(
              initialValue: widget.cuentas.any((c) => c['id'] == bolsa) ? bolsa : null,
              decoration: const InputDecoration(labelText: 'Cuenta'),
              items: [for (final c in widget.cuentas) DropdownMenuItem(value: c['id'] as String, child: Text('${c['nombre']}'))],
              onChanged: (v) => setState(() => bolsa = v!),
            ),
            esp,
          ] else ...[
            Text('Cuenta: ${widget.cuentas.first['nombre']}'),
            esp,
          ],
          TextField(
            controller: monto,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
            decoration: InputDecoration(labelText: '¿Cuánto?', prefixText: '\$ ', helperText: aviso, helperMaxLines: 3, errorText: error, errorMaxLines: 3,
                helperStyle: TextStyle(color: Theme.of(context).colorScheme.error)),
            onChanged: (_) => setState(() => error = null),
            onSubmitted: (_) => _ok(),
          ),
          esp,
          RadioGroup<bool>(
            groupValue: deBanca,
            onChanged: (v) => setState(() => deBanca = v!),
            child: Column(children: [
              for (final (v, a, b) in guardar
                  ? [(true, 'Sale de Banca', 'Se resta de Banca; la venta del día no cambia'), (false, 'Es dinero aparte', 'Banca no cambia')]
                  : [(false, 'Se gastó', 'Banca no cambia'), (true, 'Regresa a Banca', 'Se suma a Banca')])
                RadioListTile<bool>(contentPadding: EdgeInsets.zero, value: v, title: Text(a), subtitle: Text(b)),
            ]),
          ),
          TextField(
              controller: concepto,
              decoration: InputDecoration(labelText: 'Nota (opcional)', hintText: guardar ? 'Ej. comida de la semana' : 'Ej. mercado')),
          esp,
          OutlinedButton.icon(
            icon: const Icon(Icons.event),
            label: Text(DateFormat("EEEE d 'de' MMMM", 'es').format(fecha)),
            onPressed: () async {
              final d = await showDatePicker(context: context, initialDate: fecha, firstDate: DateTime(2026), lastDate: DateTime.now().add(const Duration(days: 1)));
              if (d != null) setState(() => fecha = d);
            },
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
        FilledButton(
            onPressed: guardando || n(monto.text) <= 0 ? null : _ok, child: Text(guardar ? 'Guardar' : 'Sacar')),
      ],
    );
  }
}
