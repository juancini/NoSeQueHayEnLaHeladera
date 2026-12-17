import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'paste_invite_dialog.dart';

class QrScannerPage extends StatefulWidget {
  const QrScannerPage({super.key});

  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Escanear invitación')),
        body: Column(
          children: [
            Expanded(
              child: MobileScanner(
                onDetect: (capture) {
                  if (_handled) return;
                  if (capture.barcodes.isEmpty) return;
                  final value = capture.barcodes.first.rawValue;
                  if (value == null) return;
                  _handled = true;
                  Navigator.of(context).pop(value);
                },
                errorBuilder: (context, error, child) => _CameraError(
                  permissionDenied:
                      error.errorCode == MobileScannerErrorCode.permissionDenied,
                  onPaste: _pasteInvite,
                ),
              ),
            ),
            const SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Alineá el código QR dentro del recuadro',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _pasteInvite,
          icon: const Icon(Icons.content_paste),
          label: const Text('Pegar invitación'),
        ),
      );

  Future<void> _pasteInvite() async {
    final payload = await askForPastedInvite(context);
    if (payload != null && mounted) {
      Navigator.of(context).pop(payload);
    }
  }
}

class _CameraError extends StatelessWidget {
  const _CameraError({
    required this.permissionDenied,
    required this.onPaste,
  });

  final bool permissionDenied;
  final VoidCallback onPaste;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.no_photography_outlined, size: 48),
              const SizedBox(height: 16),
              Text(
                permissionDenied
                    ? 'No hay permiso para usar la cámara. Podés habilitarlo en la configuración del teléfono o pegar la invitación.'
                    : 'No se pudo iniciar la cámara. Podés intentarlo de nuevo o pegar la invitación.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onPaste,
                icon: const Icon(Icons.content_paste),
                label: const Text('Pegar invitación'),
              ),
            ],
          ),
        ),
      );
}
