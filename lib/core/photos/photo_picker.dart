import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

enum PhotoFrom { camera, gallery }

/// Takes or chooses a photo of a person, already shrunk to a small JPEG
/// that fits on their Firestore record (no paid Storage plan needed).
abstract class PhotoPicker {
  const PhotoPicker();

  /// Longest side, in pixels. Plenty for a face on a phone screen.
  static const size = 240.0;

  /// The security rules refuse anything bigger.
  static const maxBytes = 100 * 1024;

  /// Swapped for a fake in tests.
  static PhotoPicker instance = const DevicePhotoPicker();

  /// The photo, or null if the person cancelled.
  Future<Uint8List?> pick(PhotoFrom from);

  /// Longest side of a bill's photo, in pixels: enough to read it.
  static const billSize = 1200.0;

  /// The security rules refuse a bill's photo bigger than this.
  static const maxBillBytes = 800 * 1024;

  /// A photo of a bill (machinery register), kept larger than a face so
  /// the writing stays readable: about 1,200 px, usually 150–300 KB.
  Future<Uint8List?> pickBill(PhotoFrom from) => pick(from);
}

class DevicePhotoPicker extends PhotoPicker {
  const DevicePhotoPicker();

  @override
  Future<Uint8List?> pick(PhotoFrom from) async {
    final file = await ImagePicker().pickImage(
      source: from == PhotoFrom.camera
          ? ImageSource.camera
          : ImageSource.gallery,
      maxWidth: PhotoPicker.size,
      maxHeight: PhotoPicker.size,
      imageQuality: 70,
      // Faces are photographed with the front camera more often, but a
      // supervisor photographs a worker: the back camera.
      preferredCameraDevice: CameraDevice.rear,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    return file.readAsBytes();
  }

  @override
  Future<Uint8List?> pickBill(PhotoFrom from) async {
    final file = await ImagePicker().pickImage(
      source: from == PhotoFrom.camera
          ? ImageSource.camera
          : ImageSource.gallery,
      maxWidth: PhotoPicker.billSize,
      maxHeight: PhotoPicker.billSize,
      imageQuality: 70,
      preferredCameraDevice: CameraDevice.rear,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    return file.readAsBytes();
  }
}
