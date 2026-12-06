import 'dart:io';
import 'package:flutter/painting.dart';
import 'settings_store.dart';
import 'trakt.dart';

/// حساب التطبيق المعروض. إذا مسجّل دخول Trakt فالاسم والصورة من Trakt (ما نلمس الحساب المحلي،
/// حتى إذا طلعت من Trakt يرجع حسابك المحلي مثل ما كان). وإلا الحساب المحلي.
class Account {
  /// الاسم والصورة جايين من Trakt
  static bool get fromTrakt => Trakt.loggedIn && TraktStore.impName.isNotEmpty;

  static String get name => fromTrakt ? TraktStore.impName : SettingsStore.profileName;

  /// مسار الصورة المعروضة (من Trakt إذا موجودة، وإلا المحلية)
  static String get photoPath {
    if (Trakt.loggedIn) {
      final t = TraktStore.impPhotoPath;
      if (t.isNotEmpty && File(t).existsSync()) return t;
    }
    return SettingsStore.profilePhoto;
  }

  static ImageProvider? get avatar {
    final p = photoPath;
    if (p.isEmpty) return null;
    final f = File(p);
    return f.existsSync() ? FileImage(f) : null;
  }
}
