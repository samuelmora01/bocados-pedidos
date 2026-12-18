import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../tema.dart';

/// Lo que leyó el escáner: el contenido del código y su tipo (QR, CODE_128…).
class CodigoLeido {
  const CodigoLeido(this.texto, this.formato);
  final String texto;
  final String formato;
}

/// Cámara para leer el QR o el código de barras de un recibo. Devuelve el primer código que lee.
/// Lee QR, Data Matrix, PDF417, Aztec y los códigos de barras comunes (Code 128/39/93, EAN, UPC, ITF, Codabar).
class EscanerPage extends StatefulWidget {
  const EscanerPage({super.key});

  @override
  State<EscanerPage> createState() => _EscanerPageState();
}

class _EscanerPageState extends State<EscanerPage> {
  final _control = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates, formats: const [BarcodeFormat.all]);
  bool _listo = false;

  void _alDetectar(BarcodeCapture c) {
    if (_listo) return;
    for (final b in c.barcodes) {
      final t = (b.rawValue ?? '').trim();
      if (t.isEmpty) continue;
      _listo = true;
      Navigator.pop(context, CodigoLeido(t, _nombreFormato(b.format)));
      return;
    }
  }

  static String _nombreFormato(BarcodeFormat f) => switch (f) {
    BarcodeFormat.qrCode => 'QR_CODE',
    BarcodeFormat.code128 => 'CODE_128',
    BarcodeFormat.code39 => 'CODE_39',
    BarcodeFormat.code93 => 'CODE_93',
    BarcodeFormat.ean13 => 'EAN_13',
    BarcodeFormat.ean8 => 'EAN_8',
    BarcodeFormat.upcA => 'UPC_A',
    BarcodeFormat.upcE => 'UPC_E',
    BarcodeFormat.itf14 || BarcodeFormat.itf2of5 || BarcodeFormat.itf2of5WithChecksum => 'ITF',
    BarcodeFormat.codabar => 'CODABAR',
    BarcodeFormat.pdf417 => 'PDF_417',
    BarcodeFormat.dataMatrix => 'DATA_MATRIX',
    BarcodeFormat.aztec => 'AZTEC',
    _ => f.name.toUpperCase(),
  };

  Future<void> _escribir() async {
    final ctl = TextEditingController();
    final t = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Escribir el código'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Número o código del recibo'),
          style: const TextStyle(fontSize: 18),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, ctl.text.trim()), child: const Text('Usar')),
        ],
      ),
    );
    ctl.dispose();
    if (t != null && t.isNotEmpty && mounted) {
      _listo = true;
      Navigator.pop(context, CodigoLeido(t, 'MANUAL'));
    }
  }

  @override
  void dispose() {
    _control.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Escanear recibo', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [IconButton(tooltip: 'Linterna', icon: const Icon(Icons.flashlight_on_outlined), onPressed: () => _control.toggleTorch())],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _control,
            onDetect: _alDetectar,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? 'La app no tiene permiso para usar la cámara. Actívalo en Ajustes del teléfono, o escribe el código.'
                      : 'No se pudo abrir la cámara (${error.errorCode.name}). Puedes escribir el código.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 18),
                ),
              ),
            ),
          ),
          // Marco guía
          Center(
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                border: Border.all(color: Marca.turquesa, width: 4),
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Pon el código del recibo dentro del cuadro, con buena luz.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), backgroundColor: Colors.white, foregroundColor: Marca.carbon),
                    onPressed: _escribir,
                    icon: const Icon(Icons.keyboard),
                    label: const Text('Escribir el código', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
