import 'package:flutter/widgets.dart';

/// The ad formats of AdMob.
enum AdType {
  appOpen,
  interstitial,
  rewarded,
  rewardedInterstitial,
  native,
  banner,
}

/// How much room a native ad takes.
enum NativeSize {
  /// A strip, for example above the bottom bar of Home.
  small,

  /// Picture, text and button, for example on the language screen.
  big,

  /// The whole page, for example between two intro pages.
  full,
}

/// What a full-screen ad reports after `show`.
enum AdEvent { shown, impression, rewarded, closed, failed }

/// Everything the network needs to load one ad.
class AdLoad {
  const AdLoad({
    required this.type,
    required this.unitId,
    required this.onPaid,
    required this.onClick,
    this.size = NativeSize.big,
    this.factoryId = '',
    this.colors = const {},
    this.collapsible = false,
  });

  final AdType type;
  final String unitId;
  final void Function(double value, String currency, String precision) onPaid;
  final VoidCallback onClick;

  /// Native ads: the size, the layout registered on the native side, and the
  /// colours (hex) for Google's template when that layout does not exist.
  final NativeSize size;
  final String factoryId;
  final Map<String, String> colors;

  /// Banners only.
  final bool collapsible;
}

/// An ad that has loaded.
abstract class LoadedAd {
  void dispose();
}

/// A loaded full-screen ad. It can be shown once.
abstract class FullScreenAd implements LoadedAd {
  void show(void Function(AdEvent event) onEvent);
}

/// A loaded native ad or banner.
abstract class ViewAd implements LoadedAd {
  /// The height the ad needs, or null when it fits the height of its place.
  double? get height;

  Widget build();
}

/// The only part that talks to the ads SDK. Tests pass their own to
/// `Ads.useAdapter`.
abstract class AdAdapter {
  /// Asks for consent and tracking, then starts the SDK. False when no ad may
  /// be requested, because a consent the user has to give is still missing.
  Future<bool> start({
    required bool consent,
    required bool testGdpr,
    required List<String> testDevices,
  });

  /// True when Settings has to offer the privacy options form.
  Future<bool> privacyOptionsRequired();

  /// Shows that form. Returns what [start] returns, throws when it fails.
  Future<bool> showPrivacyOptions();

  /// These two throw when there is no ad.
  Future<FullScreenAd> loadFullScreen(AdLoad ad);
  Future<ViewAd> loadView(AdLoad ad);

  /// True when the app comes to the front, false when the user leaves it. An
  /// ad or another screen of the app on top does not count as leaving.
  Stream<bool> get appState;
}
