import 'package:heladera_sync/heladera_sync.dart';

import '../../groceries/data/drawing_image_storage.dart';

/// What this phone syncs. The rules are shared with the server.
class SyncDataStore extends SyncStore {
  SyncDataStore(super.database, {DrawingStore? imageStorage})
      : super(imageStorage: imageStorage ?? DrawingImageStorage());
}
