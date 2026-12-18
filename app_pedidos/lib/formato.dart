// Formatos sin dependencias (evita el paquete intl para mantener la app liviana).
import 'dart:math';

import 'package:flutter/services.dart';

/// 85000 → "85.000" (sin el signo $).
String miles(num valor) => dinero(valor).replaceFirst(r'$ ', '');

/// "85.000" → 85000.
double leerPesos(String texto) => double.tryParse(texto.replaceAll('.', '').replaceAll(',', '.').trim()) ?? 0;

/// Campo de pesos: solo números y pone los puntos de miles mientras se escribe (85.000).
class PesosFormatter extends TextInputFormatter {
  const PesosFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue viejo, TextEditingValue nuevo) {
    final digitos = nuevo.text.replaceAll(RegExp(r'\D'), '');
    if (digitos.isEmpty) return const TextEditingValue();
    final t = miles(int.parse(digitos.length > 12 ? digitos.substring(0, 12) : digitos));
    return TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
  }
}

String dinero(num valor) {
  final n = valor.round();
  final s = n.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return '${n < 0 ? '-' : ''}\$ $b';
}

/// Cantidades: 2 → "2", 1.5 → "1,5".
String cantidad(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString().replaceAll('.', ',');

String hora(DateTime t) {
  final l = t.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '$h:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'a. m.' : 'p. m.'}';
}

/// 8 → "8 a. m.", 15 → "3 p. m."
String horaDelDia(int h) => h == 0
    ? '12 a. m.'
    : h < 12
    ? '$h a. m.'
    : h == 12
    ? '12 p. m.'
    : '${h - 12} p. m.';

const _dias = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
const _meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

/// "2026-11-17" → "mar 17 nov"
String fechaCorta(String iso) {
  final d = DateTime.parse(iso);
  return '${_dias[d.weekday - 1]} ${d.day} ${_meses[d.month - 1]}';
}

String fechaIso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String sumarDias(String iso, int n) {
  final d = DateTime.parse(iso);
  return fechaIso(DateTime(d.year, d.month, d.day + n));
}

/// Quita tildes y pasa a minúsculas para buscar "salpicon" y encontrar "Salpicón".
String normalizar(String s) {
  const de = 'áéíóúüñÁÉÍÓÚÜÑ';
  const a = 'aeiouunAEIOUUN';
  final b = StringBuffer();
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    final i = de.indexOf(c);
    b.write(i >= 0 ? a[i] : c);
  }
  return b.toString().toLowerCase();
}

/// Identificador único de una venta (32 caracteres hex). Lo genera el celular para que,
/// si reintenta por mala señal, el servidor reconozca la venta y no la duplique.
String nuevoUid() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}
