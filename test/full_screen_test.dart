import 'package:app_ads_kit/app_ads_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_network.dart';

/// Interstitials, splash and intro ads, rewarded ads.
void main() {
  const place = MyAds.introInter;

  group('when the app goes on', () {
    adTest('a second after the ad appeared, so the next screen is behind it',
        (kit) async {
      await kit.init();
      final events = <String>[];
      place
          .show(then: () => events.add('then'), onShown: () => events.add('ad'))
          .then((shown) => events.add('done $shown'));
      await kit.wait(100);
      expect(events, ['ad']);
      await kit.wait(800);
      expect(events, ['ad']);
      await kit.wait(200);
      expect(events, ['ad', 'then', 'done true']);
      expect(kit.network.open.isOpen, isTrue, reason: 'the ad is still open');
      kit.network.open.close();
      await kit.wait(2000);
      expect(events, hasLength(3), reason: 'only once');
    });

    adTest('at once when the ad is closed sooner', (kit) async {
      await kit.init();
      var went = 0;
      place.show(then: () => went++);
      await kit.wait(200);
      kit.network.open.close();
      await kit.wait(50);
      expect(went, 1);
      await kit.wait(3000);
      expect(went, 1);
    });

    adTest('wait: only after the ad was closed', (kit) async {
      await kit.init();
      var went = 0;
      place.show(wait: true, then: () => went++);
      await kit.wait(20000);
      expect(went, 0);
      kit.network.open.close();
      await kit.wait(50);
      expect(went, 1);
    });

    for (final (name, prepare) in <(String, void Function(Kit))>[
      ('there is no ad', (kit) => kit.network.empty.add('introInter')),
      ('the ad cannot be shown', (kit) => kit.network.act = Act.fail),
      ('the SDK throws', (kit) => kit.network.act = Act.crash),
      ('the user is offline', (kit) => kit.online = false),
      ('the user is premium', (kit) => kit.premium = true),
    ]) {
      adTest('at once, without an ad, when $name', (kit) async {
        await kit.init();
        prepare(kit);
        var went = 0;
        bool? shown;
        place.show(then: () => went++).then((value) => shown = value);
        await kit.wait(100);
        expect(went, 1);
        expect(shown, isFalse);

        // The next ad works again.
        kit
          ..online = true
          ..premium = false
          ..network.act = Act.close
          ..network.empty.clear();
        place.show().then((value) => shown = value);
        await kit.wait(100);
        expect(shown, isTrue);
      });
    }

    adTest('after 8 seconds when the SDK says nothing at all', (kit) async {
      await kit.init();
      kit.network.act = Act.silent;
      var went = 0;
      place.show(wait: true, then: () => went++);
      await kit.wait(7900);
      expect(went, 0);
      await kit.wait(300);
      expect(went, 1);
      kit.network.act = Act.close;
      bool? shown;
      place.show().then((value) => shown = value);
      await kit.wait(100);
      expect(shown, isTrue, reason: 'ads are not blocked afterwards');
    });

    adTest('after 5 minutes when "closed" never comes', (kit) async {
      await kit.init();
      var went = 0;
      place.show(wait: true, then: () => went++);
      await kit.wait(100);
      expect(Ads.showing.value, isTrue);
      await kit.wait(5 * 60 * 1000);
      expect(went, 1);
      expect(Ads.showing.value, isFalse);
    });
  });

  group('Ads.closed, for a screen that opened behind the ad', () {
    /// The screen asks for a permission as soon as no ad is in front of it.
    List<String> open(Kit kit) {
      final events = <String>[];
      place.show(
        onShown: () => events.add('ad'),
        then: () {
          events.add('screen');
          Ads.closed.then((_) => events.add('permission'));
        },
      );
      return events;
    }

    adTest('it completes when the ad was closed', (kit) async {
      await kit.init();
      final events = open(kit);
      await kit.wait(20000);
      expect(events, ['ad', 'screen']);
      kit.network.open.close();
      await kit.wait(50);
      expect(events, ['ad', 'screen', 'permission']);
    });

    for (final (name, prepare) in <(String, void Function(Kit))>[
      ('there is no ad', (kit) => kit.network.empty.add('introInter')),
      ('the user is premium', (kit) => kit.premium = true),
      ('the ad cannot be shown', (kit) => kit.network.act = Act.fail),
    ]) {
      adTest('at once when $name', (kit) async {
        prepare(kit);
        await kit.init();
        final events = open(kit);
        await kit.wait(100);
        expect(events, ['screen', 'permission']);
      });
    }

    adTest('an ad that is still loading counts, it opens in a moment',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 2);
      place.show();
      var closed = false;
      await kit.wait(100);
      Ads.closed.then((_) => closed = true);
      await kit.wait(5000);
      expect(closed, isFalse);
      kit.network.open.close();
      await kit.wait(50);
      expect(closed, isTrue);
    });

    adTest('an ad that never reports "closed" does not hold it for ever',
        (kit) async {
      await kit.init();
      final events = open(kit);
      await kit.wait(6 * 60 * 1000);
      expect(events.last, 'permission');
    });

    adTest('before Ads.init and without any ad: at once', (kit) async {
      var closed = false;
      Ads.closed.then((_) => closed = true);
      await kit.wait(50);
      expect(closed, isTrue);
    });
  });

  group('requests', () {
    adTest('load twice, then show: one request', (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 1);
      place.load();
      place.load();
      await kit.wait(1100);
      expect(place.isReady, isTrue);
      expect(await place.load(), isTrue);
      place.show();
      await kit.wait(100);
      expect(kit.network.count('show introInter'), 1);
      expect(kit.requests, 1);
    });

    adTest('show while the ad is still loading: it takes that one',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 2);
      place.load();
      await kit.wait(500);
      place.show();
      await kit.wait(2000);
      expect(kit.network.count('show introInter'), 1);
      expect(kit.requests, 1);
    });

    adTest('a network that throws at once does not block the place',
        (kit) async {
      final network = _ThrowsAtOnce();
      Ads.useAdapter(network, clock: kit.tester.binding.clock.now);
      await kit.init();
      expect(await place.load(), isFalse);
      expect(await MyAds.nativeHome.load(), isFalse);

      network.broken = false;
      await kit.wait(31000); // a native ad waits before it tries again
      expect(await place.load(), isTrue);
      expect(await MyAds.nativeHome.load(), isTrue);
    });

    adTest('an ad that comes too late is kept for the next time', (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 14);
      var went = 0;
      place.show(then: () => went++);
      await kit.wait(10100);
      expect(went, 1);
      expect(kit.network.count('show introInter'), 0);
      await kit.wait(5000);
      expect(kit.network.count('show introInter'), 0, reason: 'never late');
      expect(place.isReady, isTrue);
      place.show();
      await kit.wait(100);
      expect(kit.network.count('show introInter'), 1);
      expect(kit.requests, 1);
    });

    adTest('waitSec is the time a place waits', (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 5);
      const quick = InterstitialPlace('introInter', waitSec: 2);
      var went = 0;
      quick.show(then: () => went++);
      await kit.wait(1900);
      expect(went, 0);
      await kit.wait(200);
      expect(went, 1);
    });

    adTest('a request without any answer does not block the place for ever',
        (kit) async {
      await kit.init();
      kit.network.dead.add('introInter');
      place.load();
      await kit.wait(61000);
      kit.network.dead.clear();
      expect(await place.load(), isTrue);
      expect(kit.requests, 2);
    });

    adTest('an old ad is replaced: 1 hour, app open 4 hours', (kit) async {
      await kit.init();
      await place.load();
      await MyAds.introAppOpen.load();
      await kit.wait(54 * 60 * 1000);
      expect(place.isReady, isTrue);
      await kit.wait(2 * 60 * 1000);
      expect(place.isReady, isFalse);
      expect(MyAds.introAppOpen.isReady, isTrue);
      expect(await place.load(), isTrue);
      expect(kit.network.count('dispose introInter'), 1);
      expect(kit.network.count('load introInter'), 2);
      await kit.wait(3 * 60 * 60 * 1000);
      expect(MyAds.introAppOpen.isReady, isFalse);
    });

    adTest('bought while the ad loads: it is thrown away', (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 2);
      var went = 0;
      place.show(then: () => went++);
      await kit.wait(500);
      await kit.buy();
      await kit.wait(2000);
      expect(went, 1);
      expect(kit.network.count('show introInter'), 0);
      expect(kit.network.count('dispose introInter'), 1);
    });

    adTest('bought while an ad waits: it is thrown away', (kit) async {
      await kit.init();
      await place.load();
      await kit.buy();
      expect(kit.network.count('dispose introInter'), 1);
      expect(place.isReady, isFalse);
    });

    adTest('two loads, one slow to find out that it is online: no block',
        (kit) async {
      final answers = [0, 100, 1000]; // the first one is for Ads.init
      kit.init(isOnline: () async {
        final ms = answers.isEmpty ? 0 : answers.removeAt(0);
        await Future<void>.delayed(Duration(milliseconds: ms));
        return true;
      });
      await kit.wait(100);
      final loads = <bool>[];
      place.load().then(loads.add);
      place.load().then(loads.add);
      await kit.wait(1200);
      expect(loads, [true, true]);
      expect(kit.requests, 1);
      for (var i = 2; i < 4; i++) {
        place.show();
        await kit.wait(100);
        kit.network.open.close();
        await kit.wait(100);
        expect(kit.requests, i - 1, reason: 'show number ${i - 1}');
      }
    });

    adTest('bought while the internet is checked: no request', (kit) async {
      kit.init(isOnline: () async {
        await Future<void>.delayed(const Duration(seconds: 1));
        return true;
      });
      await kit.wait(1100);
      final loads = <bool>[];
      place.load().then(loads.add);
      await kit.buy();
      await kit.wait(1100);
      expect(loads, [false]);
      expect(kit.requests, 0);
    });

    adTest('isOnline throws: the ads and the app go on', (kit) async {
      await kit.init(isOnline: () async => throw StateError('no plugin'));
      var went = 0;
      place.show(then: () => went++);
      await kit.wait(1200);
      expect(went, 1);
      expect(kit.network.count('show introInter'), 1);
    });

    adTest('the log has the reason of a failed load', (kit) async {
      await kit.init();
      kit.network.empty.add('introInter');
      await place.load();
      expect(kit.log, contains('introInter: failed to load, 3: No fill.'));
    });

    adTest('an ad is disposed after it was closed', (kit) async {
      await kit.init();
      place.show();
      await kit.wait(100);
      expect(kit.network.count('dispose introInter'), 0);
      kit.network.open.close();
      expect(kit.network.count('dispose introInter'), 1);
    });
  });

  group('two at once', () {
    adTest('a second call goes on at once and shows no second ad', (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 1);
      var first = 0;
      var second = 0;
      place.show(then: () => first++);
      await kit.wait(100);
      MyAds.interOpen.show(then: () => second++);
      await kit.wait(100);
      expect((first, second), (0, 1), reason: 'the first one is loading');
      await kit.wait(1000);
      MyAds.interOpen.show(then: () => second++);
      await kit.wait(100);
      expect(second, 2, reason: 'the first one is open');
      expect(kit.requests, 1);
    });

    adTest('a second tap on the button: one ad, and the app goes on once',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 2);
      var opened = 0;
      Future<bool> tap() => MyAds.interOpen.show(then: () => opened++);
      tap();
      await kit.wait(500);
      tap();
      await kit.wait(100);
      expect(opened, 0, reason: 'the first tap waits for its ad');
      await kit.wait(1500);
      expect(Ads.showing.value, isTrue);
      await kit.wait(1000);
      expect(opened, 1);
      kit.network.open.close();
      await kit.wait(100);
      expect(opened, 1);
      expect(kit.requests, 1);

      // Nor does it count for `every: 2`.
      kit.network.act = Act.close;
      final shown = <bool>[];
      for (var i = 0; i < 2; i++) {
        tap().then(shown.add);
        await kit.wait(3500);
      }
      expect(shown, [false, true]);
      expect(opened, 3);
    });

    adTest('a second tap with showFirst: the same', (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 2);
      var opened = 0;
      for (var i = 0; i < 3; i++) {
        Ads.showFirst(MyAds.intro, then: () => opened++);
        await kit.wait(100);
      }
      await kit.wait(2000);
      kit.network.open.close();
      await kit.wait(2000);
      expect(opened, 1);
      expect(kit.requests, 1);
    });

    adTest('the next screen may use the same ad: it goes on at once',
        (kit) async {
      await kit.init();
      final went = <String>[];
      place.show(then: () => went.add('first'));
      await kit.wait(1200);
      expect(went, ['first']);
      expect(Ads.showing.value, isTrue, reason: 'the screen is behind the ad');
      place.show(then: () => went.add('second'));
      await kit.wait(100);
      expect(went, ['first', 'second']);
    });
  });

  group('the "loading ad" dialog', () {
    adTest('is shown while the ad loads and gone before it appears',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 1);
      var loaderAtShow = <bool>[];
      place.show(onShown: () => loaderAtShow = [...kit.loader]);
      await kit.wait(500);
      expect(kit.loader, [true]);
      await kit.wait(700);
      expect(loaderAtShow, [true, false]);
    });

    adTest('is hidden again when there is no ad', (kit) async {
      await kit.init();
      kit.network.empty.add('introInter');
      place.show();
      await kit.wait(100);
      expect(kit.loader, [true, false]);
    });

    adTest('is not shown for an ad that is ready, on the splash, or offline',
        (kit) async {
      await kit.init();
      await place.load();
      kit.network.act = Act.close;
      place.show();
      await kit.wait(100);
      Ads.showSplash(MyAds.splash);
      await kit.wait(100);
      kit.online = false;
      place.show();
      await kit.wait(100);
      expect(kit.loader, isEmpty);
    });

    adTest('that throws does not stop the app', (kit) async {
      await kit.init(onLoading: (_) => throw StateError('no context'));
      var went = 0;
      place.show(then: () => went++);
      await kit.wait(1200);
      expect(went, 1);
      place.show(then: () => went++);
      await kit.wait(1200);
      expect(went, 2);
    });
  });

  group('showFirst, splash and intro', () {
    adTest('the second ad is only requested when the first has none',
        (kit) async {
      await kit.init();
      kit.network.act = Act.close;
      Ads.showSplash(MyAds.splash);
      await kit.wait(100);
      expect(kit.network.log.where((e) => e.startsWith('load')),
          ['load splashAppOpen']);

      kit.network.log.clear();
      kit.network.empty.add('splashAppOpen');
      Ads.showSplash(MyAds.splash);
      await kit.wait(100);
      expect(kit.network.log, contains('show splashInter'));
    });

    adTest('the first is off: straight to the second', (kit) async {
      await kit.init(values: json({'introAppOpen': '11'}));
      Ads.showFirst(MyAds.intro);
      await kit.wait(100);
      expect(kit.network.log.skip(1), ['load introInter', 'show introInter']);
      expect(kit.loader, [true, false]);
    });

    adTest('10 seconds for both together', (kit) async {
      await kit.init();
      kit.network
        ..delay = const Duration(seconds: 6)
        ..empty.add('splashAppOpen');
      var went = 0;
      Ads.showSplash(MyAds.splash, then: () => went++);
      await kit.wait(9900);
      expect(went, 0);
      await kit.wait(200);
      expect(went, 1);
    });

    for (final (name, values, premium) in [
      ('both ids are off', {'splashAppOpen': '11', 'splashInter': '11'}, false),
      ('the user is premium', <String, dynamic>{}, true),
    ]) {
      adTest('the splash stays 3 seconds when $name', (kit) async {
        kit.premium = premium;
        await kit.init(values: json(values));
        var went = 0;
        Ads.showSplash(MyAds.splash, then: () => went++);
        await kit.wait(2900);
        expect(went, 0);
        await kit.wait(200);
        expect(went, 1);
        expect(kit.requests, 0);
      });
    }

    adTest('the 3 seconds include the time the ad took to fail', (kit) async {
      await kit.init();
      kit.network
        ..delay = const Duration(seconds: 2)
        ..empty.addAll(['splashAppOpen', 'splashInter']);
      var went = 0;
      Ads.showSplash(MyAds.splash, then: () => went++);
      await kit.wait(3900);
      expect(went, 0);
      await kit.wait(200);
      expect(went, 1, reason: '2 + 2 seconds of loading, no more waiting');
    });

    adTest('wait: the app goes on after the ad was closed', (kit) async {
      await kit.init();
      var went = 0;
      Ads.showSplash(MyAds.splash, wait: true, then: () => went++);
      await kit.wait(5000);
      expect(went, 0);
      kit.network.open.close();
      await kit.wait(50);
      expect(went, 1);
    });
  });

  group('rewarded', () {
    const reward = RewardedPlace('rewardCoins');

    Future<List<bool?>> watch(
        Kit kit, void Function(FakeFullScreen ad) user) async {
      final result = <bool?>[];
      reward.show().then(result.add);
      await kit.wait(100);
      expect(result, isEmpty, reason: 'waits for the user');
      user(kit.network.open);
      await kit.wait(50);
      return result;
    }

    adTest('watched to the end: true', (kit) async {
      await kit.init();
      final result = await watch(
          kit,
          (ad) => ad
            ..earn()
            ..close());
      expect(result, [true]);
      expect(kit.loader, [true, false]);
    });

    adTest('closed early: false', (kit) async {
      await kit.init();
      expect(await watch(kit, (ad) => ad.close()), [false]);
    });

    adTest('a second tap on the button: one ad, and nothing for the tap',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 1);
      final first = <bool?>[];
      reward.show().then(first.add);
      await kit.wait(100);
      expect(await reward.show(), isFalse, reason: 'it is loading');
      await kit.wait(1000);
      expect(await reward.show(), isFalse, reason: 'it is open');
      kit.network.open
        ..earn()
        ..close();
      await kit.wait(50);
      expect(first, [true]);
      expect(kit.requests, 1);
    });

    adTest('no ad: null', (kit) async {
      await kit.init();
      kit.network.empty.add('rewardCoins');
      expect(await reward.show(), isNull);
    });

    adTest('offline: null', (kit) async {
      await kit.init();
      kit.online = false;
      expect(await reward.show(), isNull);
    });

    adTest('premium user, or the place is off: true, with no request',
        (kit) async {
      await kit.init(values: json({'rewardCoins': '11'}));
      expect(await reward.show(), isTrue);
      kit.premium = true;
      expect(await reward.show(), isTrue);
      expect(kit.requests, 0);
    });

    adTest('before Ads.init: null, so nothing is given away', (kit) async {
      expect(await reward.show(), isNull);
    });
  });
}

/// Its methods are not `async`, so the error comes before any future.
class _ThrowsAtOnce extends FakeNetwork {
  bool broken = true;

  @override
  Future<FullScreenAd> loadFullScreen(AdLoad ad) =>
      broken ? throw 'no network' : super.loadFullScreen(ad);

  @override
  Future<ViewAd> loadView(AdLoad ad) =>
      broken ? throw 'no network' : super.loadView(ad);
}
