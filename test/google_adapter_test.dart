import 'dart:async';

import 'package:app_ads_kit/app_ads_kit.dart';
import 'package:app_ads_kit/src/ad_view.dart';
import 'package:app_ads_kit/src/google_adapter.dart';
import 'package:flutter/foundation.dart';
// Its replacement needs a newer Flutter than this package.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart' as google;
import 'package:google_mobile_ads/src/ad_instance_manager.dart';
import 'package:google_mobile_ads/src/ump/user_messaging_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_network.dart' show MyAds, json;

/// The real plugin on top of a fake Android or iOS side: the calls and events
/// are the ones of the plugin's own source.
class Native {
  Native(this.tester) {
    _mock(_ads, _onAds);
    _mock(_ump, _onUmp);
    _mock(SystemChannels.platform_views, (call) async {
      return switch (call.method) {
        'create' => 1,
        'resize' => {
            'width': call.arguments['width'],
            'height': call.arguments['height'],
          },
        _ => null,
      };
    });
    _mock(const MethodChannel('app_tracking_transparency'), (call) async {
      calls.add(call.method);
      return 3;
    });
    // Old versions of the plugin never answer this one.
    _mock(const MethodChannel('$_name/app_state_method'), (call) {
      calls.add('app state ${call.method}');
      return Completer<Object?>().future;
    });
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('$_name/app_state_event'),
      MockStreamHandler.inline(onListen: (_, events) {
        calls.add('app state listen');
        appState = events;
      }),
    );
  }

  static const _name = 'plugins.flutter.io/google_mobile_ads';
  static final _codec = StandardMethodCodec(AdMessageCodec());
  static final _ads = MethodChannel(_name, _codec);
  static final _ump =
      MethodChannel('$_name/ump', StandardMethodCodec(UserMessagingCodec()));

  final WidgetTester tester;
  final List<String> calls = [];
  final Map<String, Map<Object?, Object?>> args = {};
  MockStreamHandlerEventSink? appState;

  bool ios = false;
  bool noFill = false;
  bool noLayout = false;
  bool showThrows = false;
  bool consentFails = false;
  bool formFails = false;
  bool canRequestAds = true;
  int privacy = 0;
  int? bannerHeight = 64;

  void _mock(MethodChannel channel, Future<Object?>? Function(MethodCall) on) =>
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, on);

  int get _adId => _lastId;
  int _lastId = -1;

  Future<Object?> _onAds(MethodCall call) async {
    if (call.method == '_init') return null;
    calls.add(call.method);
    final arguments = call.arguments;
    if (arguments is Map) args[call.method] = arguments;
    if (call.method == 'MobileAds#initialize') {
      return google.InitializationStatus({});
    }
    if (call.method.contains('BannerAdSize')) return bannerHeight;
    if (call.method == 'showAdWithoutView' && showThrows) {
      throw PlatformException(code: 'AdShowError', message: 'Ad failed.');
    }
    if (call.method.startsWith('load')) {
      if (noLayout && arguments['factoryId'] != null) {
        throw PlatformException(
          code: 'NativeAdError',
          message: 'No NativeAdFactory with id: ${arguments['factoryId']}',
        );
      }
      _lastId = arguments['adId'] as int;
      Timer(const Duration(milliseconds: 50), () {
        if (noFill) {
          send('onAdFailedToLoad', {
            'loadAdError':
                google.LoadAdError(3, 'com.google.ads', 'No fill.', null),
          });
        } else {
          send('onAdLoaded');
        }
      });
    }
    return null;
  }

  Future<Object?> _onUmp(MethodCall call) async {
    calls.add(call.method.split('#').last);
    final arguments = call.arguments;
    if (arguments is Map) args[call.method.split('#').last] = arguments;
    return switch (call.method.split('#').last) {
      'requestConsentInfoUpdate' when consentFails =>
        throw PlatformException(code: '2', message: 'no internet'),
      'showPrivacyOptionsForm' ||
      'loadAndShowConsentFormIfRequired' when formFails =>
        throw PlatformException(code: '7', message: 'no form'),
      'canRequestAds' => canRequestAds,
      'getPrivacyOptionsRequirementStatus' => privacy,
      _ => null,
    };
  }

  /// An event of the last ad.
  void send(String event, [Map<String, Object?> more = const {}]) {
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _name,
      _codec.encodeMethodCall(MethodCall('onAdEvent', {
        'adId': _adId,
        'eventName': event,
        ...more,
      })),
      (_) {},
    );
  }

  void shown() {
    send(
        ios ? 'adWillPresentFullScreenContent' : 'onAdShowedFullScreenContent');
    send(ios ? 'adDidRecordImpression' : 'onAdImpression');
  }

  void closed() => send(
      ios ? 'adDidDismissFullScreenContent' : 'onAdDismissedFullScreenContent');

  Future<void> wait([int ms = 200]) async {
    for (var left = ms; left > 0; left -= 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
}

void main() {
  final paid = <RevenueEvent>[];
  final log = <String>[];
  final printed = <String?>[];

  Future<void> init({List<String> testDevices = const [], bool gdpr = false}) =>
      Ads.init(
        values: json(),
        isPremium: () => false,
        onRevenue: paid.add,
        testMode: false,
        testDevices: testDevices,
        testGdpr: gdpr,
        log: log.add,
      );

  void nativeTest(String name, Future<void> Function(Native native) body,
      {bool ios = false}) {
    testWidgets(ios ? '$name (iOS)' : name, (tester) async {
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride =
          ios ? TargetPlatform.iOS : TargetPlatform.android;
      final print = debugPrint;
      debugPrint = (text, {wrapWidth}) => printed.add(text);
      paid.clear();
      log.clear();
      printed.clear();
      final native = Native(tester)..ios = ios;
      Ads.useAdapter(GoogleAdAdapter(), clock: tester.binding.clock.now);
      try {
        await body(native);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 6));
        expect(printed, isEmpty, reason: 'the app has its own log');
      } finally {
        debugDefaultTargetPlatformOverride = null;
        debugPrint = print;
      }
    });
  }

  group('start', () {
    nativeTest('consent, form, may we, then the SDK', (native) async {
      await init();
      expect(native.calls, [
        'requestConsentInfoUpdate',
        'loadAndShowConsentFormIfRequired',
        'canRequestAds',
        'MobileAds#initialize',
        'getPrivacyOptionsRequirementStatus',
      ]);
      expect(Ads.privacyOptionsRequired, isFalse);
    });

    nativeTest('Apple asks before the SDK starts', (native) async {
      await init();
      expect(native.calls, [
        'requestConsentInfoUpdate',
        'loadAndShowConsentFormIfRequired',
        'canRequestAds',
        'getPrivacyOptionsRequirementStatus',
        'requestTrackingAuthorization',
        'MobileAds#initialize',
        'getPrivacyOptionsRequirementStatus',
      ]);
    }, ios: true);

    nativeTest('Apple does not ask a user who got the consent form',
        (native) async {
      native.privacy = 1;
      await init();
      expect(native.calls, isNot(contains('requestTrackingAuthorization')));
      expect(native.calls, contains('MobileAds#initialize'));
      expect(Ads.privacyOptionsRequired, isTrue);
    }, ios: true);

    nativeTest('Apple still asks when the consent update fails',
        (native) async {
      native.consentFails = true;
      await init();
      expect(
        native.calls,
        containsAllInOrder(
            ['requestTrackingAuthorization', 'MobileAds#initialize']),
      );
    }, ios: true);

    nativeTest('the user has not answered: no SDK, no request', (native) async {
      native.canRequestAds = false;
      await init();
      expect(await MyAds.introInter.load(), isFalse);
      expect(native.calls, isNot(contains('MobileAds#initialize')));
      expect(native.calls, isNot(contains('loadInterstitialAd')));

      native.canRequestAds = true;
      await Ads.showPrivacyOptions();
      expect(
          native.calls,
          containsAllInOrder(
              ['showPrivacyOptionsForm', 'MobileAds#initialize']));
      MyAds.introInter.load();
      await native.wait();
      expect(MyAds.introInter.isReady, isTrue);
    });

    nativeTest('the privacy form fails: false', (native) async {
      await init();
      native.formFails = true;
      expect(await Ads.showPrivacyOptions(), isFalse);
      expect(log.last, 'privacy options: 7: no form');
    });

    nativeTest('the update fails: the app starts, with ads', (native) async {
      native
        ..consentFails = true
        ..canRequestAds = false;
      await init();
      expect(log, contains('consent: no internet'));
      MyAds.introInter.load();
      await native.wait();
      expect(MyAds.introInter.isReady, isTrue);
    });

    nativeTest('the consent form fails: no ads, and the log says why',
        (native) async {
      native
        ..formFails = true
        ..canRequestAds = false;
      await init();
      expect(log, contains('consent form: no form'));
      expect(await MyAds.introInter.load(), isFalse);
      expect(native.calls, isNot(contains('MobileAds#initialize')));
    });

    nativeTest('test devices and a test user in Europe', (native) async {
      await init(testDevices: ['A1'], gdpr: true);
      final params = native.args['requestConsentInfoUpdate']!['params']
          as google.ConsentRequestParameters;
      expect(params.consentDebugSettings!.debugGeography,
          google.DebugGeography.debugGeographyEea);
      expect(params.consentDebugSettings!.testIdentifiers, ['A1']);
      expect(
        native.calls,
        containsAllInOrder(
            ['MobileAds#updateRequestConfiguration', 'MobileAds#initialize']),
      );
      expect(
          native.args['MobileAds#updateRequestConfiguration']!['testDeviceIds'],
          ['A1']);
    });
  });

  for (final ios in [false, true]) {
    group(ios ? 'full-screen on iOS' : 'full-screen on Android', () {
      const reward = RewardedPlace('rewardCoins');
      const rewardOther = RewardedPlace('rewardCoins', interstitial: true);

      for (final (place, load) in [
        (MyAds.introInter, 'loadInterstitialAd'),
        (MyAds.introAppOpen, 'loadAppOpenAd'),
      ]) {
        nativeTest('$load: load, show, go on, close, dispose', (native) async {
          await init();
          native.calls.clear();
          var went = 0;
          place.show(then: () => went++);
          await native.wait();
          expect(native.args[load]!['adUnitId'], 'ca-app-pub-1/${place.key}');
          native.shown();
          expect(Ads.showing.value, isTrue);
          expect(went, 0);
          await native.wait(1100);
          expect(went, 1);
          native.closed();
          await native.wait();
          expect(Ads.showing.value, isFalse);
          expect(native.calls, [
            load,
            if (!ios) 'setImmersiveMode',
            'showAdWithoutView',
            'disposeAd',
          ]);
        }, ios: ios);
      }

      for (final (place, load, event) in [
        (reward, 'loadRewardedAd', 'onRewardedAdUserEarnedReward'),
        (
          rewardOther,
          'loadRewardedInterstitialAd',
          'onRewardedInterstitialAdUserEarnedReward'
        ),
      ]) {
        nativeTest('$load: earned, and closed early', (native) async {
          await init();
          for (final earned in [true, false]) {
            bool? result;
            place.show().then((value) => result = value);
            await native.wait();
            native.shown();
            if (earned) {
              native.send(event, {'rewardItem': google.RewardItem(1, 'coin')});
            }
            expect(result, isNull);
            native.closed();
            await native.wait();
            expect(result, earned);
          }
          expect(native.calls, contains(load));
        }, ios: ios);
      }

      nativeTest('it cannot be shown: the app goes on', (native) async {
        await init();
        var went = 0;
        MyAds.introInter.show(then: () => went++);
        await native.wait();
        native.send(
          ios
              ? 'didFailToPresentFullScreenContentWithError'
              : 'onFailedToShowFullScreenContent',
          {'error': google.AdError(3, 'com.google.ads', 'not in front')},
        );
        await native.wait();
        expect(went, 1);
        expect(native.calls.last, 'disposeAd');
      }, ios: ios);

      nativeTest('"show" is an error: the app goes on', (native) async {
        native.showThrows = true;
        await init();
        var went = 0;
        MyAds.introInter.show(then: () => went++);
        await native.wait();
        expect(went, 1);
        expect(native.tester.takeException(), isNull);
        expect(log, contains(contains('Ad failed.')));
      }, ios: ios);

      nativeTest('no fill: the log has code and message', (native) async {
        native.noFill = true;
        await init();
        MyAds.introInter.load();
        await native.wait();
        expect(log, contains('introInter: failed to load, 3: No fill.'));
      }, ios: ios);

      nativeTest('a paid event', (native) async {
        await init();
        MyAds.introInter.show();
        await native.wait();
        native
          ..shown()
          ..send('onPaidEvent',
              {'valueMicros': 1500000, 'precision': 3, 'currencyCode': 'USD'});
        await native.wait();
        native.closed();
        expect(paid.single.value, 1.5);
        expect(paid.single.currency, 'USD');
        expect(paid.single.precision, 'precise');
        expect(paid.single.unitId, 'ca-app-pub-1/introInter');
      }, ios: ios);
    });
  }

  group('native', () {
    Future<void> page(Native native, Widget child) async {
      await native.tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Column(children: [child]))),
      );
      await native.wait(300);
    }

    for (final ios in [false, true]) {
      nativeTest("the app's own layout", (native) async {
        await init();
        await page(native, MyAds.nativeHome.widget());
        expect(find.byType(google.AdWidget), findsOneWidget);
        expect(native.args['loadNativeAd']!['factoryId'], 'smallNativeAds');
        expect(native.args['loadNativeAd']!['nativeTemplateStyle'], isNull);
        expect(native.calls, isNot(contains('disposeAd')));

        native.send('onPaidEvent',
            {'valueMicros': 1000, 'precision': 1, 'currencyCode': 'USD'});
        await native.wait();
        expect(paid.single.place, 'nativeHome');

        await page(native, const SizedBox());
        expect(native.calls.last, 'disposeAd');
        expect(native.tester.takeException(), isNull);
      }, ios: ios);
    }

    nativeTest("no layout in the app: Google's template in the app's colours",
        (native) async {
      native.noLayout = true;
      await init();
      await page(native, MyAds.nativeFirst.widget());
      expect(find.byType(google.AdWidget), findsOneWidget);
      final style = native.args['loadNativeAd']!['nativeTemplateStyle']
          as google.NativeTemplateStyle;
      expect(style.templateType, google.TemplateType.medium);
      expect(style.mainBackgroundColor, const Color(0xFF342F38));
      expect(style.callToActionTextStyle!.backgroundColor,
          const Color(0xFF6F34FF));
      expect(native.args['loadNativeAd']!['factoryId'], isNull);
      expect(
        native.tester.getSize(find.byType(google.AdWidget)).height,
        greaterThanOrEqualTo(330),
      );
      expect(log.where((line) => line.contains('failed')), isEmpty);
      expect(
        log,
        contains('No NativeAdFactory with id: bigNativeAds. '
            "Google's template is used"),
      );
    });

    nativeTest('no fill: no second try with the template', (native) async {
      native.noFill = true;
      await init();
      await page(native, MyAds.nativeFirst.widget());
      expect(native.calls.where((e) => e == 'loadNativeAd'), hasLength(1));
      expect(native.calls.last, 'disposeAd', reason: 'of the empty ad object');
      expect(native.tester.getSize(find.byType(AdView)).height, 0);
    });

    nativeTest('the second ad replaces the first in the same place',
        (native) async {
      await init();
      await page(native, MyAds.nativeFirst.widget());
      await page(native, MyAds.nativeSecond.widget());
      expect(find.byType(google.AdWidget), findsOneWidget);
      expect(native.tester.takeException(), isNull);
      expect(native.calls.where((e) => e == 'disposeAd'), hasLength(1));
    });

    nativeTest('the same ad moves to the page on top and back', (native) async {
      await init();
      await page(native, MyAds.nativeHome.widget());
      final navigator =
          native.tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push<void>(MaterialPageRoute(
        builder: (_) => Column(children: [MyAds.nativeHome.widget()]),
      ));
      await native.wait(1000);
      expect(native.tester.takeException(), isNull);
      expect(find.byType(google.AdWidget), findsOneWidget);
      navigator.pop();
      await native.wait(1000);
      expect(native.tester.takeException(), isNull);
      expect(find.byType(google.AdWidget), findsOneWidget);
      expect(native.calls.where((e) => e == 'loadNativeAd'), hasLength(1));
    });
  });

  group('banner', () {
    Future<void> page(Native native, BannerPlace place) async {
      await init();
      await native.tester.pumpWidget(
        MaterialApp(home: Column(children: [place.widget()])),
      );
      await native.wait(300);
    }

    double height(Native native) =>
        native.tester.getSize(find.byType(google.AdWidget)).height;

    nativeTest('as wide as the screen, as high as Google says', (native) async {
      await page(native, const BannerPlace('bannerInfo'));
      expect(height(native), 64);
      expect(
          (native.args['loadBannerAd']!['size'] as google.AdSize).width, 800);
    });

    nativeTest('no adaptive size: the normal 320 x 50', (native) async {
      native.bannerHeight = null;
      await page(native, const BannerPlace('bannerInfo'));
      expect(height(native), 50);
    });

    nativeTest('it refreshes itself, with and without a new ad',
        (native) async {
      await page(native, const BannerPlace('bannerInfo'));
      native
        ..send('onAdLoaded')
        ..send('onAdFailedToLoad', {
          'loadAdError': google.LoadAdError(3, 'x', 'No fill.', null),
        })
        ..send('onAdLoaded');
      await native.wait();
      expect(native.tester.takeException(), isNull);
      expect(find.byType(google.AdWidget), findsOneWidget);
      expect(native.calls, isNot(contains('disposeAd')));
    });

    nativeTest('collapsible', (native) async {
      await page(native, const BannerPlace('bannerInfo', collapsible: true));
      final request =
          native.args['loadBannerAd']!['request'] as google.AdRequest;
      expect(request.extras, {'collapsible': 'bottom'});
    });
  });

  for (final ios in [false, true]) {
    nativeTest('app open ad: out of the app and back', (native) async {
      await init();
      MyAds.comeBack.showOnReturn();
      await native.wait();
      expect(native.calls,
          containsAllInOrder(['app state start', 'app state listen']));
      native.appState!.success('foreground'); // Android repeats the start
      await native.wait();
      expect(native.calls, isNot(contains('showAdWithoutView')));
      native.appState!.success('background');
      await native.wait();
      native.appState!.success('foreground');
      await native.wait();
      expect(native.calls, contains('showAdWithoutView'));
      native
        ..shown()
        ..closed();
      await native.wait();
      expect(MyAds.comeBack.isReady, isTrue, reason: 'the next one is loaded');
    }, ios: ios);
  }
}
