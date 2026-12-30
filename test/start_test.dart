import 'dart:async';
import 'dart:convert';

import 'package:app_ads_kit/app_ads_kit.dart';
// Its replacement needs a newer Flutter than this package.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_network.dart';

/// `Ads.init`: consent, the saved values, the colours, and paid events.
void main() {
  group('consent and SDK', () {
    adTest('come first, once, and nothing is requested before', (kit) async {
      kit.network.startGate = Completer();
      kit.init();
      await kit.wait(100);
      MyAds.splashInter.load();
      MyAds.nativeFirst.load();
      await kit.wait(5000);
      expect(kit.network.log, ['start consent:true gdpr:false devices:[]']);
      kit.network.startGate!.complete();
      await kit.wait(100);
      expect(kit.network.log.skip(1), ['load splashInter', 'load nativeFirst']);
    });

    adTest('the time in the consent form is not the waiting time of an ad',
        (kit) async {
      kit.network.startGate = Completer();
      kit.init();
      await kit.wait(100);
      bool? shown;
      MyAds.introInter.show().then((value) => shown = value);
      await kit.wait(40000);
      expect(shown, isNull);
      kit.network.startGate!.complete();
      await kit.wait(1200);
      expect(shown, isTrue);
    });

    adTest('the same for the second ad of the splash', (kit) async {
      kit.network
        ..startGate = Completer()
        ..empty.add('splashAppOpen');
      kit.init();
      await kit.wait(100);
      Ads.showSplash(MyAds.splash);
      await kit.wait(40000);
      kit.network.startGate!.complete();
      await kit.wait(100);
      expect(kit.network.count('show splashInter'), 1);
    });

    adTest('init completes after them', (kit) async {
      kit.network.startGate = Completer();
      var ready = false;
      kit.init().then((_) => ready = true);
      await kit.wait(3000);
      expect(ready, isFalse);
      kit.network.startGate!.complete();
      await kit.wait(50);
      expect(ready, isTrue);
    });

    adTest('no consent: no request at all, and the app goes on', (kit) async {
      kit.network.allowed = false;
      await kit.init();
      var went = 0;
      Ads.showSplash(MyAds.splash, then: () => went++);
      expect(await MyAds.nativeHome.load(), isFalse);
      await kit.wait(3100);
      expect(went, 1);
      expect(kit.requests, 0);
      expect(kit.log.join('\n'), contains('consent'));
    });

    adTest('started offline: consent and ads wait for the internet',
        (kit) async {
      kit.online = false;
      await kit.init();
      var went = 0;
      Ads.showSplash(MyAds.splash, then: () => went++);
      await kit.wait(3100);
      expect(went, 1);
      expect(kit.network.log, isEmpty);

      kit.online = true;
      await kit.tester.pumpWidget(MaterialApp(home: MyAds.nativeHome.widget()));
      await kit.wait(100);
      expect(kit.network.log,
          ['start consent:true gdpr:false devices:[]', 'load nativeHome']);
      expect(find.text('ad nativeHome'), findsOneWidget);
    });

    adTest('consent given later in Settings: ads load', (kit) async {
      kit.network.allowed = false;
      await kit.init();
      await kit.tester.pumpWidget(MaterialApp(home: MyAds.nativeHome.widget()));
      await kit.wait(100);
      expect(kit.requests, 0);
      kit.network.allowed = true;
      await Ads.showPrivacyOptions();
      await kit.wait(100);
      expect(find.text('ad nativeHome'), findsOneWidget);
    });

    adTest('an error at the start does not stop the ads or the app',
        (kit) async {
      kit.network.startError = StateError('no plugin');
      await kit.init();
      expect(await MyAds.splashInter.load(), isTrue);
    });

    adTest('a premium user is not asked, until premium ends', (kit) async {
      kit.premium = true;
      await kit.init();
      expect(kit.network.log, isEmpty);
      kit.premium = false;
      await MyAds.introInter.load();
      expect(kit.network.log.first, startsWith('start'));
    });

    adTest('privacyOptionsRequired and showPrivacyOptions', (kit) async {
      expect(Ads.privacyOptionsRequired, isFalse);
      kit.network.privacy = true;
      await kit.init();
      expect(Ads.privacyOptionsRequired, isTrue);
      expect(await Ads.showPrivacyOptions(), isTrue);
      expect(kit.network.log.last, 'privacy form');
    });

    adTest('the privacy form cannot be opened: false, ads go on', (kit) async {
      await kit.init();
      kit.network.startError = '7: no form';
      expect(await Ads.showPrivacyOptions(), isFalse);
      expect(await MyAds.splashInter.load(), isTrue);
    });

    adTest('init again: consent is not asked again', (kit) async {
      await kit.init();
      await kit.init(values: json({'splashInter': 'ca-app-pub-1/new'}));
      await MyAds.splashInter.load();
      expect(kit.network.log.where((e) => e.startsWith('start')), hasLength(1));
      expect(kit.network.requests.single.unitId, 'ca-app-pub-1/new');
    });

    adTest('the test options reach the SDK', (kit) async {
      await Ads.init(
        values: json(),
        isPremium: () => false,
        testGdpr: true,
        testDevices: ['A1'],
        manageConsent: false,
      );
      expect(kit.network.log, ['start consent:false gdpr:true devices:[A1]']);
    });

    adTest('two arguments are enough, and it is test mode then', (kit) async {
      await Ads.init(values: json(), isPremium: () => false);
      bool? shown;
      MyAds.introInter.show().then((value) => shown = value);
      await kit.wait(1200);
      expect(shown, isTrue);
      expect(kit.network.requests.single.unitId,
          startsWith('ca-app-pub-3940256099942544/'));
    });
  });

  group('the last values', () {
    adTest('are saved and used when Firebase gives none', (kit) async {
      await kit.init(values: json({'splashInter': 'ca-app-pub-1/saved'}));
      Ads.useAdapter(kit.network, clock: kit.tester.binding.clock.now);
      await kit.init(values: {});
      await MyAds.splashInter.load();
      expect(kit.network.requests.single.unitId, 'ca-app-pub-1/saved');
    });

    adTest('Ads.values has the ones in use, for the switches of the app',
        (kit) async {
      expect(Ads.values, isEmpty, reason: 'before Ads.init');
      await kit.init(values: json({'mine': 5}));
      expect(Ads.values['mine'], 5);
      Ads.useAdapter(kit.network, clock: kit.tester.binding.clock.now);
      await kit.init(values: {});
      expect(Ads.values['mine'], 5, reason: 'the saved ones');
    });

    adTest('are replaced by new ones, not mixed with them', (kit) async {
      await kit.init(values: json());
      await kit.init(values: {'splashInter': 'ca-app-pub-1/only'});
      Ads.useAdapter(kit.network, clock: kit.tester.binding.clock.now);
      await kit.init(values: {});
      expect(MyAds.splashInter.isOn, isTrue);
      expect(MyAds.nativeHome.isOn, isFalse);
    });

    adTest('the first launch without internet: no ads, no crash', (kit) async {
      await kit.init(values: {});
      expect(await MyAds.splashInter.load(), isFalse);
      expect(kit.requests, 0);
    });

    for (final saved in ['{broken', '[1]', '5']) {
      adTest('a saved text that is not a JSON object is ignored: $saved',
          (kit) async {
        SharedPreferences.setMockInitialValues({'app_ads_kit_values': saved});
        await kit.init(values: {});
        expect(MyAds.splashInter.isOn, isFalse);
      });
    }

    adTest('values that cannot be saved are still used', (kit) async {
      await kit.init(values: json({'odd': DateTime(2026)}));
      expect(await MyAds.splashInter.load(), isTrue);
    });

    adTest('the JSON is saved as it is', (kit) async {
      await kit.init(values: json({'more': 1}));
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString('app_ads_kit_values')!),
          json({'more': 1}));
    });
  });

  group('the colours', () {
    Future<Map<String, String>> colors(
        Kit kit, Map<String, dynamic> values) async {
      await kit.init(values: json(values));
      await MyAds.nativeHome.load();
      return kit.network.requests.last.colors;
    }

    adTest('a dark look by default', (kit) async {
      expect(await colors(kit, {}), {
        'nativeBGColor': '#342F38',
        'headerTextColor': '#FFFFFF',
        'bodyTextColor': '#FFFFFF',
        'btnBgColor': '#6F34FF',
        'btnTextColor': '#FFFFFF',
      });
    });

    adTest('from the values; one that is no colour is ignored', (kit) async {
      final all = await colors(kit, {
        'btnBgColor': '#00ff00',
        'nativeBGColor': 'red',
        'bodyTextColor': '#12345',
        'headerTextColor': '#80FFFFFF',
      });
      expect(all['btnBgColor'], '#00ff00');
      expect(all['nativeBGColor'], '#342F38');
      expect(all['bodyTextColor'], '#FFFFFF');
      expect(all['headerTextColor'], '#80FFFFFF');
    });
  });

  group('revenue', () {
    Future<void> watch(Kit kit,
        {bool testMode = false,
        FutureOr<void> Function(RevenueEvent)? onRevenue}) async {
      await kit.init(
        values: json({'introInter': 'ca-app-pub-1/abc'}),
        testMode: testMode,
        onRevenue: onRevenue,
      );
      kit.network.act = Act.close;
      MyAds.introInter.show();
      await kit.wait(100);
    }

    adTest('every paid event goes to the app, ready for Firebase', (kit) async {
      await watch(kit);
      final event = kit.paid.single;
      expect(event.event, 'ad_impression');
      expect(event.place, 'introInter');
      expect(event.unitId, 'ca-app-pub-1/abc');
      expect(event.params, {
        'ad_platform': 'AdMob',
        'ad_format': 'interstitial',
        'ad_unit_name': 'introInter',
        'value': 1.5,
        'currency': 'USD',
        'precision_type': 'precise',
      });
    });

    adTest('in test mode the id is still the one of the values', (kit) async {
      await watch(kit, testMode: true);
      expect(kit.paid.single.unitId, 'ca-app-pub-1/abc');
    });

    adTest('native ads and banners too', (kit) async {
      await kit.init();
      await MyAds.nativeHome.load();
      kit.network.requests.single.onPaid(0.002, 'INR', 'estimated');
      await kit.wait(50);
      expect(kit.paid.single.params['ad_format'], 'native');
      expect(kit.paid.single.value, 0.002);
    });

    for (final (name, onRevenue) in <(String, FutureOr<void> Function(Object))>[
      ('throws', (_) => throw StateError('no Firebase')),
      ('fails later', (_) async => throw StateError('no Firebase')),
    ]) {
      adTest('a callback that $name does not stop the ad', (kit) async {
        await watch(kit, onRevenue: onRevenue);
        expect(kit.log.join('\n'), contains('onRevenue: Bad state'));
        expect(kit.network.count('dispose abc'), 1);
      });
    }
  });
}
