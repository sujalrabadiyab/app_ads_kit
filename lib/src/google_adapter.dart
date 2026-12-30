import 'dart:async';

import 'package:app_tracking_transparency/app_tracking_transparency.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'adapter.dart';
import 'engine.dart';

void _log(String text) => engine.log?.call(text);

/// Google Mobile Ads and its consent form (UMP).
class GoogleAdAdapter implements AdAdapter {
  // ---- start ----------------------------------------------------------------

  @override
  Future<bool> start({
    required bool consent,
    required bool testGdpr,
    required List<String> testDevices,
  }) async {
    var allowed = true;
    if (consent) {
      try {
        allowed = await _askConsent(testGdpr, testDevices);
      } catch (error) {
        _log('consent: $error');
      }
    }
    if (testDevices.isNotEmpty) {
      await MobileAds.instance.updateRequestConfiguration(
        RequestConfiguration(testDeviceIds: testDevices),
      );
    }
    if (allowed) await _initialize();
    return allowed;
  }

  /// A slow mediation network must not hold the app back.
  Future<void> _initialize() => MobileAds.instance
      .initialize()
      .then((_) {})
      .timeout(const Duration(seconds: 8), onTimeout: () {});

  /// The order Google asks for. False only when Google says that this user has
  /// to answer first. A failed update (no internet, no message in the AdMob
  /// console) does not switch the ads off.
  Future<bool> _askConsent(bool testGdpr, List<String> testDevices) async {
    var allowed = true;
    final updated = await _updateConsent(testGdpr, testDevices)
        .timeout(const Duration(seconds: 8), onTimeout: () => false);
    if (updated) {
      // Comes back at once when no form is needed, else when it is answered.
      await ConsentForm.loadAndShowConsentFormIfRequired((error) {
        if (error != null) _log('consent form: ${error.message}');
      });
      allowed = await ConsentInformation.instance.canRequestAds();
    }
    // A user who got the consent form is not asked a second time by Apple.
    if (defaultTargetPlatform == TargetPlatform.iOS &&
        !await privacyOptionsRequired()) {
      await AppTrackingTransparency.requestTrackingAuthorization();
    }
    return allowed;
  }

  Future<bool> _updateConsent(bool testGdpr, List<String> testDevices) {
    final done = Completer<bool>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(
        consentDebugSettings: testGdpr
            ? ConsentDebugSettings(
                debugGeography: DebugGeography.debugGeographyEea,
                testIdentifiers: testDevices,
              )
            : null,
      ),
      () => done.complete(true),
      (error) {
        _log('consent: ${error.message}');
        done.complete(false);
      },
    );
    return done.future;
  }

  @override
  Future<bool> privacyOptionsRequired() async =>
      await ConsentInformation.instance.getPrivacyOptionsRequirementStatus() ==
      PrivacyOptionsRequirementStatus.required;

  @override
  Future<bool> showPrivacyOptions() async {
    final done = Completer<FormError?>();
    ConsentForm.showPrivacyOptionsForm(done.complete);
    final error = await done.future;
    if (error != null) throw '${error.errorCode}: ${error.message}';
    final allowed = await ConsentInformation.instance.canRequestAds();
    if (allowed) await _initialize();
    return allowed;
  }

  // ---- full-screen ads ------------------------------------------------------

  @override
  Future<FullScreenAd> loadFullScreen(AdLoad ad) {
    final done = Completer<FullScreenAd>();
    void failed(LoadAdError error) => done.completeError(_short(error));

    void loaded<T extends AdWithoutView>(
      T google,
      void Function(FullScreenContentCallback<T> callback) listen,
      Future<void> Function(void Function(AdEvent event) onEvent) show,
    ) {
      google.onPaidEvent = _paid(ad);
      done.complete(_FullScreen(google, (onEvent) async {
        listen(FullScreenContentCallback<T>(
          onAdShowedFullScreenContent: (_) => onEvent(AdEvent.shown),
          onAdImpression: (_) => onEvent(AdEvent.impression),
          onAdDismissedFullScreenContent: (_) => onEvent(AdEvent.closed),
          onAdFailedToShowFullScreenContent: (_, error) {
            _log('show: ${_short(error)}');
            onEvent(AdEvent.failed);
          },
          onAdClicked: (_) => ad.onClick(),
        ));
        try {
          await google.setImmersiveMode(true);
          await show(onEvent);
        } catch (error) {
          _log('show: $error');
          onEvent(AdEvent.failed);
        }
      }));
    }

    const request = AdRequest();
    final Future<void> load = switch (ad.type) {
      AdType.appOpen => AppOpenAd.load(
          adUnitId: ad.unitId,
          request: request,
          adLoadCallback: AppOpenAdLoadCallback(
            onAdLoaded: (google) => loaded(
              google,
              (callback) => google.fullScreenContentCallback = callback,
              (_) => google.show(),
            ),
            onAdFailedToLoad: failed,
          ),
        ),
      AdType.rewarded => RewardedAd.load(
          adUnitId: ad.unitId,
          request: request,
          rewardedAdLoadCallback: RewardedAdLoadCallback(
            onAdLoaded: (google) => loaded(
              google,
              (callback) => google.fullScreenContentCallback = callback,
              (onEvent) => google.show(
                onUserEarnedReward: (_, __) => onEvent(AdEvent.rewarded),
              ),
            ),
            onAdFailedToLoad: failed,
          ),
        ),
      AdType.rewardedInterstitial => RewardedInterstitialAd.load(
          adUnitId: ad.unitId,
          request: request,
          rewardedInterstitialAdLoadCallback:
              RewardedInterstitialAdLoadCallback(
            onAdLoaded: (google) => loaded(
              google,
              (callback) => google.fullScreenContentCallback = callback,
              (onEvent) => google.show(
                onUserEarnedReward: (_, __) => onEvent(AdEvent.rewarded),
              ),
            ),
            onAdFailedToLoad: failed,
          ),
        ),
      _ => InterstitialAd.load(
          adUnitId: ad.unitId,
          request: request,
          adLoadCallback: InterstitialAdLoadCallback(
            onAdLoaded: (google) => loaded(
              google,
              (callback) => google.fullScreenContentCallback = callback,
              (_) => google.show(),
            ),
            onAdFailedToLoad: failed,
          ),
        ),
    };
    load.catchError((Object error) {
      if (!done.isCompleted) done.completeError(error);
    });
    return done.future;
  }

  static OnPaidEventCallback _paid(AdLoad ad) =>
      (_, micros, precision, currency) =>
          ad.onPaid(micros / 1000000, currency, precision.name);

  static String _short(AdError error) => '${error.code}: ${error.message}';

  // ---- native ads and banners -----------------------------------------------

  @override
  Future<ViewAd> loadView(AdLoad ad) async {
    if (ad.type == AdType.banner) return _loadBanner(ad);
    try {
      return await _loadNative(ad);
    } on PlatformException catch (error) {
      // The app has no layout with this id. Nothing was requested yet, so
      // Google's own template costs no extra request.
      if (error.code != 'NativeAdError') rethrow;
      _log("${error.message}. Google's template is used");
      return _loadNative(ad, template: true);
    }
  }

  Future<ViewAd> _loadNative(AdLoad ad, {bool template = false}) {
    final small = ad.size == NativeSize.small;
    final double? height = template ? (small ? 100 : 330) : null;
    final done = Completer<ViewAd>();
    return _load(
      NativeAd(
        adUnitId: ad.unitId,
        factoryId: template ? null : ad.factoryId,
        nativeTemplateStyle: template ? _style(ad.colors, small) : null,
        request: const AdRequest(),
        listener: NativeAdListener(
          onAdLoaded: (google) =>
              done.complete(_View(google as NativeAd, height)),
          onAdFailedToLoad: (_, error) => done.completeError(_short(error)),
          onPaidEvent: _paid(ad),
          onAdClicked: (_) => ad.onClick(),
        ),
      ),
      done,
    );
  }

  Future<ViewAd> _loadBanner(AdLoad ad) async {
    final screen = WidgetsBinding.instance.platformDispatcher.views.first;
    final width = screen.physicalSize.width / screen.devicePixelRatio;
    // Its replacement does not exist in all supported versions.
    // ignore: deprecated_member_use
    final size = await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(
          width.truncate(),
        ) ??
        AdSize.banner;
    final done = Completer<ViewAd>();
    return _load(
      BannerAd(
        adUnitId: ad.unitId,
        size: size,
        request: AdRequest(
          extras: ad.collapsible ? const {'collapsible': 'bottom'} : null,
        ),
        listener: BannerAdListener(
          // A banner that refreshes itself reports both of these again.
          onAdLoaded: (google) {
            if (done.isCompleted) return;
            done.complete(_View(google as BannerAd, size.height.toDouble()));
          },
          onAdFailedToLoad: (_, error) {
            if (!done.isCompleted) done.completeError(_short(error));
          },
          onPaidEvent: _paid(ad),
          onAdClicked: (_) => ad.onClick(),
        ),
      ),
      done,
    );
  }

  static Future<ViewAd> _load(AdWithView google, Completer<ViewAd> done) async {
    google.load().catchError((Object error) {
      if (!done.isCompleted) done.completeError(error);
    });
    try {
      return await done.future;
    } catch (_) {
      google.dispose().ignore();
      rethrow;
    }
  }

  static NativeTemplateStyle _style(Map<String, String> colors, bool small) {
    Color color(String key) => parseColor(colors[key]!);
    final body = NativeTemplateTextStyle(textColor: color('bodyTextColor'));
    return NativeTemplateStyle(
      templateType: small ? TemplateType.small : TemplateType.medium,
      mainBackgroundColor: color('nativeBGColor'),
      primaryTextStyle:
          NativeTemplateTextStyle(textColor: color('headerTextColor')),
      secondaryTextStyle: body,
      tertiaryTextStyle: body,
      callToActionTextStyle: NativeTemplateTextStyle(
        textColor: color('btnTextColor'),
        backgroundColor: color('btnBgColor'),
      ),
    );
  }

  // ---- app in front or not --------------------------------------------------

  /// Google's notifier, not Flutter's lifecycle: that one also changes when an
  /// ad or another screen of this app is on top.
  @override
  Stream<bool> get appState {
    AppStateEventNotifier.startListening().ignore();
    return AppStateEventNotifier.appStateStream
        .map((state) => state == AppState.foreground);
  }
}

/// `#RRGGBB` or `#AARRGGBB`.
Color parseColor(String hex) =>
    Color(int.parse(hex.substring(1).padLeft(8, 'F'), radix: 16));

class _FullScreen implements FullScreenAd {
  _FullScreen(this._ad, this._show);

  final AdWithoutView _ad;
  final void Function(void Function(AdEvent event) onEvent) _show;

  @override
  void show(void Function(AdEvent event) onEvent) => _show(onEvent);

  @override
  void dispose() => _ad.dispose().ignore();
}

class _View implements ViewAd {
  _View(this._ad, this.height);

  final AdWithView _ad;

  @override
  final double? height;

  @override
  Widget build() => AdWidget(ad: _ad);

  @override
  void dispose() => _ad.dispose().ignore();
}
