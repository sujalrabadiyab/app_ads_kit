import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'adapter.dart';
import 'engine.dart';
import 'places.dart';

/// Start and state of all ads. The ads themselves are an [AdPlace] each,
/// declared by the app.
///
/// ```dart
/// await Ads.init(values: firebaseJson, isPremium: () => isPurchase.value);
/// Ads.showSplash([MyAds.splash], then: goOn);  // splash
/// MyAds.home.widget()                          // a native ad
/// MyAds.open.show(then: openScreen);           // an interstitial
/// MyAds.comeBack.showOnReturn();               // an app open ad
/// ```
///
/// Every call is safe at any time. When an ad is off, the user is premium or
/// anything fails, no ad is shown and the app goes on.
abstract final class Ads {
  // ---- start ----------------------------------------------------------------

  /// Call it once on the splash screen, after Remote Config. It asks for
  /// consent (GDPR, else the tracking permission on iOS) and starts the SDK.
  ///
  /// * [values]: the JSON with the ad unit ids, as it is. The last one is saved
  ///   on the phone and used on a launch where Firebase gives an empty one.
  /// * [isPremium]: true for a user who sees no ads. [premiumChanges] are the
  ///   streams that tell when to ask again, so ads leave the screen at the
  ///   moment of a purchase.
  /// * [isOnline]: no request and no loader without internet. After a start
  ///   without internet, consent and SDK start wait for the first ad.
  /// * [skipAppOpen]: true while no app open ad may show, for example on the
  ///   paywall.
  /// * [onRevenue]: every paid event, for your analytics.
  /// * [onLoading]: show or hide a "loading ad" dialog.
  /// * [nativeLoading]: your own shimmer instead of the built-in one.
  /// * [testMode]: Google's test ads. On by default in every build that is not
  ///   a release.
  /// * [testDevices], [testGdpr]: test the consent form as a user in Europe.
  ///   The log of the first run prints the id of the device.
  /// * [manageConsent]: false when the app asks for consent and tracking
  ///   itself.
  /// * [log]: default prints in every build that is not a release.
  static Future<void> init({
    required Map<String, dynamic> values,
    required bool Function() isPremium,
    List<Stream<Object?>> premiumChanges = const [],
    Future<bool> Function()? isOnline,
    bool Function()? skipAppOpen,
    FutureOr<void> Function(RevenueEvent event)? onRevenue,
    void Function(bool show)? onLoading,
    Widget Function(NativeSize size)? nativeLoading,
    bool testMode = !kReleaseMode,
    List<String> testDevices = const [],
    bool testGdpr = false,
    bool manageConsent = true,
    void Function(String message)? log,
  }) {
    engine
      ..isPremium = isPremium
      ..isOnline = isOnline
      ..skipAppOpen = skipAppOpen
      ..onRevenue = onRevenue
      ..onLoading = onLoading
      ..nativeLoading = nativeLoading
      ..testMode = testMode
      ..testDevices = testDevices
      ..testGdpr = testGdpr
      ..manageConsent = manageConsent
      ..log = log ??
          (kReleaseMode ? null : (message) => debugPrint('[ads] $message'));
    return engine.init(values, premiumChanges);
  }

  // ---- show -----------------------------------------------------------------

  /// The ad of the splash screen: [showFirst] without the "loading ad" dialog.
  /// Without an ad, the splash stays [minSec] seconds.
  static Future<bool> showSplash(
    List<FullScreenPlace> places, {
    VoidCallback? then,
    bool wait = false,
    int minSec = 3,
  }) =>
      engine.show(places, then: then, wait: wait, minSec: minSec, quiet: true);

  /// Shows the first of [places] that gets an ad, see [FullScreenPlace.show].
  /// The next one is only requested when the one before is off or has none.
  static Future<bool> showFirst(
    List<FullScreenPlace> places, {
    VoidCallback? then,
    bool wait = false,
  }) =>
      engine.show(places, then: then, wait: wait);

  /// Completes when no full-screen ad is open or about to open; at once when
  /// there is none. For a screen that may have opened behind an ad, before it
  /// asks for a permission or starts a video:
  ///
  /// ```dart
  /// Future<void> _start() async { // called in initState
  ///   await Ads.closed;
  ///   await Permission.camera.request();
  /// }
  /// ```
  static Future<void> get closed => engine.closed;

  /// Wrap everything that opens a screen outside the app: camera, gallery,
  /// share sheet, `launchUrl`. No app open ad shows on the way back.
  ///
  /// ```dart
  /// final image = await Ads.external(() => picker.pickImage(...));
  /// ```
  static Future<T> external<T>(FutureOr<T> Function() action) =>
      engine.external(action);

  // ---- state ----------------------------------------------------------------

  /// The values in use: the ones given to [init], or the last saved ones when
  /// those were empty. Empty before [init].
  static Map<String, dynamic> get values => engine.values ?? const {};

  /// For an app without `premiumChanges`: call it when premium starts or ends.
  static void premiumChanged() => engine.reload();

  /// True while a full-screen ad is open, to pause music or a video.
  static ValueListenable<bool> get showing => engine.showing;

  /// True when Settings has to offer [showPrivacyOptions].
  static bool get privacyOptionsRequired => engine.privacyOptionsRequired;

  /// Opens the form in which the user can change the consent. False when it
  /// could not be opened.
  static Future<bool> showPrivacyOptions() => engine.showPrivacyOptions();

  /// Another network, or a fake one for tests ([clock]: the time of the test).
  /// Call it before [init].
  static void useAdapter(AdAdapter adapter, {DateTime Function()? clock}) {
    engine.close();
    engine = AdsEngine(adapter, clock: clock);
  }
}
