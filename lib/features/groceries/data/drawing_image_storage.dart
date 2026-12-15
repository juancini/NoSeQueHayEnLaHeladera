import 'package:heladera_sync/heladera_sync.dart';
import 'package:path_provider/path_provider.dart';

/// The drawings of this phone, in the folder the system gives the app.
class DrawingImageStorage extends DrawingStore {
  DrawingImageStorage({
    super.documentsDirectory = getApplicationDocumentsDirectory,
  });
}
