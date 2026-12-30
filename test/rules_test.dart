import 'package:app_ads_kit/app_ads_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_network.dart';

/// When a place is on, which ad id it asks for, and how often it shows.
void main() {
  group('on or off', () {
    for (final id in ['ca-app-pub-123/456', '/123/example/native']) {
      adTest('an ad unit id is on: $id', (kit) async {
        await kit.init(values: {'nativeFull': id});
        expect(MyAds.nativeFull.isOn, isTrue);
      });
    }

    for (final (name, id) in [
      ('11', '11'),
      ('11 as a number', 11),
      ('off', 'off'),
      ('N/A', 'N/A'),
      ('an app id', 'ca-app-pub-123~456'),
      ('empty', ''),
      ('blank', ' '),
      ('null', null),
    ]) {
      adTest('an id that is $name is off and asks for nothing', (kit) async {
        await kit.init(values: json({'nativeFull': id}));
        expect(MyAds.nativeFull.isOn, isFalse);
        expect(await MyAds.nativeFull.load(), isFalse);
        expect(kit.requests, 0);
      });
    }

    adTest('a missing key is off, and the log says which one', (kit) async {
      await kit.init(values: {'splashInter': 'ca-app-pub-1/x'});
      expect(await MyAds.nativeFull.load(), isFalse);
      expect(kit.log.last, contains('"nativeFull"'));
    });

    for (final value in ['0', 0, false, 'off']) {
      adTest('a switch that is $value (${value.runtimeType}) is off',
          (kit) async {
        await kit.init(values: json({'showHomeAds': value}));
        expect(MyAds.nativeHome.isOn, isFalse);
        expect(MyAds.interOpen.isOn, isFalse);
        expect(MyAds.nativeFirst.isOn, isTrue, reason: 'has another switch');
      });
    }

    for (final value in ['1', 1, true, 'true', null]) {
      adTest('a switch that is $value (${value.runtimeType}) is on',
          (kit) async {
        await kit.init(values: json({'showHomeAds': value}));
        expect(MyAds.nativeHome.isOn, isTrue);
      });
    }

    adTest('a premium user: everything is off', (kit) async {
      kit.premium = true;
      await kit.init();
      expect(MyAds.nativeHome.isOn, isFalse);
      expect(await MyAds.nativeHome.load(), isFalse);
      expect(await MyAds.splashInter.load(), isFalse);
      expect(kit.requests, 0);
    });

    adTest('before Ads.init: off, no request, and the app goes on',
        (kit) async {
      var went = 0;
      expect(MyAds.introInter.isOn, isFalse);
      expect(await MyAds.introInter.load(), isFalse);
      expect(await MyAds.introInter.show(then: () => went++), isFalse);
      expect(went, 1);
      expect(kit.network.log, isEmpty);
    });
  });

  group('ad ids', () {
    const reward = RewardedPlace('rewardCoins');
    const rewardInterstitial = RewardedPlace('rewardCoins', interstitial: true);
    const banner = BannerPlace('bannerInfo');

    /// The ids in Google's documentation and in the plugin's own example.
    for (final (place, android, ios) in <(AdPlace, String, String)>[
      (MyAds.comeBack, '9257395921', '5575463023'),
      (MyAds.interOpen, '1033173712', '4411468910'),
      (reward, '5224354917', '1712485313'),
      (rewardInterstitial, '5354046379', '6978759866'),
      (MyAds.nativeHome, '2247696110', '3986624511'),
      (banner, '9214589741', '2435281174'),
    ]) {
      adTest('test mode asks for the test ad of ${place.type.name}',
          (kit) async {
        await kit.init(testMode: true);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        await place.load();
        expect(kit.network.requests.last.unitId,
            'ca-app-pub-3940256099942544/$android');
        expect(kit.network.requests.last.type, place.type);
        debugDefaultTargetPlatformOverride = null;

        Ads.useAdapter(kit.network, clock: kit.tester.binding.clock.now);
        await kit.init(testMode: true);
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        await place.load();
        expect(kit.network.requests.last.unitId,
            'ca-app-pub-3940256099942544/$ios');
        debugDefaultTargetPlatformOverride = null;
      });
    }

    adTest('test mode does not turn on a place that is off', (kit) async {
      await kit.init(testMode: true, values: json({'nativeHome': '11'}));
      expect(await MyAds.nativeHome.load(), isFalse);
      expect(kit.requests, 0);
    });

    adTest('without test mode the id of the values is used', (kit) async {
      await kit.init(values: json({'nativeHome': ' ca-app-pub-1/2 '}));
      await MyAds.nativeHome.load();
      expect(kit.network.requests.single.unitId, 'ca-app-pub-1/2');
    });

    adTest('native layouts: by size, or your own', (kit) async {
      await kit.init();
      const own = NativePlace('nativeSecond', factoryId: 'listTile');
      for (final place in [
        MyAds.nativeHome,
        MyAds.nativeFirst,
        MyAds.nativeFull,
        own,
      ]) {
        await place.load();
      }
      expect(kit.network.requests.map((r) => r.factoryId),
          ['smallNativeAds', 'bigNativeAds', 'fullNativeAds', 'listTile']);
    });
  });

  group('how often', () {
    /// Taps [times] times; true for each tap that showed an ad.
    Future<List<bool>> tap(Kit kit, int times,
        [FullScreenPlace place = MyAds.interOpen]) async {
      kit.network.act = Act.close;
      final shown = <bool>[];
      for (var i = 0; i < times; i++) {
        place.show().then(shown.add);
        await kit.wait(100);
      }
      return shown;
    }

    adTest('interOpen: every second tap, the first one shows', (kit) async {
      await kit.init();
      expect(await tap(kit, 5), [true, false, true, false, true]);
      expect(kit.requests, 3, reason: 'a skipped tap asks for no ad');
    });

    adTest('everySecond "0": every tap', (kit) async {
      await kit.init(values: json({'everySecond': '0'}));
      expect(await tap(kit, 3), [true, true, true]);
    });

    adTest('skipNext: a returning user has no ad on the first tap',
        (kit) async {
      await kit.init();
      MyAds.interOpen.skipNext();
      expect(await tap(kit, 4), [false, true, false, true]);
    });

    adTest('resetCount: the next tap shows an ad again', (kit) async {
      await kit.init();
      expect(await tap(kit, 1), [true]);
      MyAds.interOpen.resetCount();
      expect(await tap(kit, 2), [true, false]);
    });

    adTest('a tap while the place is off does not count', (kit) async {
      await kit.init();
      kit.premium = true;
      expect(await tap(kit, 1), [false]);
      kit.premium = false;
      expect(await tap(kit, 2), [true, false]);
    });

    adTest('a tap while offline does not count', (kit) async {
      await kit.init();
      kit.online = false;
      expect(await tap(kit, 3), [false, false, false]);
      kit.online = true;
      expect(await tap(kit, 2), [true, false]);
    });

    adTest('minSecondsBetween', (kit) async {
      await kit.init();
      const place = InterstitialPlace('introInter', minSecondsBetween: 30);
      expect(await tap(kit, 2, place), [true, false]);
      await kit.wait(30000);
      expect(await tap(kit, 1, place), [true]);
    });

    adTest('adRules in the values change the numbers', (kit) async {
      await kit.init(
        values: json({
          'adRules': {
            'interOpen': {'every': 3},
            'introInter': {'minSecondsBetween': '20'},
          },
        }),
      );
      expect(await tap(kit, 4), [true, false, false, true]);
      expect(await tap(kit, 2, MyAds.introInter), [true, false]);
    });

    for (final rules in <Object>[
      'text',
      ['list'],
      {'interOpen': 5},
      {
        'interOpen': {'every': 'often'},
      },
    ]) {
      adTest('adRules that make no sense change nothing: $rules', (kit) async {
        await kit.init(values: json({'adRules': rules}));
        expect(await tap(kit, 3), [true, false, true]);
      });
    }

    adTest('adRules every 0 is the same as 1, not a crash', (kit) async {
      await kit.init(
        values: json({
          'adRules': {
            'interOpen': {'every': 0},
          },
        }),
      );
      expect(await tap(kit, 2), [true, true]);
    });
  });
}
