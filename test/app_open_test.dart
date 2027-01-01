import 'dart:async';

import 'package:app_ads_kit/app_ads_kit.dart';
// Its replacement needs a newer Flutter than this package.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_network.dart';

/// The app open ad when the user comes back to the app.
void main() {
  const show = 'show comeBack';
  const load = 'load comeBack';

  int shown(Kit kit) => kit.network.count(show);

  group('comes back', () {
    adTest('nothing is loaded or shown before showOnReturn', (kit) async {
      await kit.init();
      await kit.leaveAndReturn();
      expect(kit.requests, 0);
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      expect(kit.network.count(load), 1);
      expect(shown(kit), 0, reason: 'not at the start');
    });

    adTest('every time, with no pause between', (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      for (var i = 1; i <= 3; i++) {
        await kit.leaveAndReturn(away: 100);
        expect(shown(kit), i);
        kit.network.open.close();
        await kit.wait(100);
      }
      expect(kit.network.count(load), 4, reason: 'one per ad, one waiting');
    });

    adTest('showOnReturn again on the next visit of Home: no second request',
        (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      expect(kit.network.count(load), 1);
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
      expect(kit.network.count('listen'), 1);
    });

    adTest('not ready: no late ad, the next return has one', (kit) async {
      await kit.init();
      kit.network.empty.add('comeBack');
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      kit.network
        ..empty.clear()
        ..delay = const Duration(seconds: 3);
      await kit.leaveAndReturn();
      await kit.wait(5000);
      expect(shown(kit), 0);
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });

    adTest('it could not load: it is asked for again when the user leaves',
        (kit) async {
      await kit.init();
      kit.network.empty.add('comeBack');
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      kit.network.empty.clear();
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
      expect(kit.network.count(load), 2);
    });

    adTest('older than 4 hours: a new one', (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn();
      await kit.wait(5 * 60 * 60 * 1000);
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
      expect(kit.network.count(load), 2);
      expect(kit.network.fullScreens.first.disposed, isTrue);
    });

    adTest('"back in front" at the start or twice is not a return',
        (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      kit.network.front
        ..add(true)
        ..add(true);
      await kit.wait(100);
      expect(shown(kit), 0);
    });

    adTest('another place, for example one of your own', (kit) async {
      await kit.init(values: json({'myOpen': 'ca-app-pub-1/mine'}));
      const AppOpenPlace('myOpen').showOnReturn();
      await kit.wait(100);
      await kit.leaveAndReturn();
      expect(kit.network.count('show mine'), 1);
      expect(kit.loader, isEmpty);
    });
  });

  group('stays away', () {
    for (final (name, values) in [
      ('its id is 11', {'comeBack': '11'}),
      ('it has no id', {'comeBack': null}),
    ]) {
      adTest('when $name', (kit) async {
        await kit.init(values: json(values));
        MyAds.comeBack.showOnReturn();
        await kit.leaveAndReturn();
        expect(kit.requests, 0);
      });
    }

    adTest('for a premium user, also when it was loaded before', (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      await kit.buy();
      await kit.leaveAndReturn();
      expect(shown(kit), 0);
      expect(kit.network.count(load), 1);
      await kit.buy(false);
      await kit.leaveAndReturn();
      expect(shown(kit), 1, reason: 'premium ended');
    });

    adTest('while skipAppOpen says so', (kit) async {
      var paywall = true;
      await kit.init(skipAppOpen: () => paywall);
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      await kit.leaveAndReturn();
      expect(shown(kit), 0);
      paywall = false;
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });

    adTest('while another full-screen ad is open', (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      MyAds.introInter.show();
      await kit.wait(100);
      await kit.leaveAndReturn();
      kit.network.open.close();
      await kit.wait(100);
      expect(shown(kit), 0);
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });

    adTest('while another ad is loading for the user', (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      kit.network.delay = const Duration(seconds: 3);
      MyAds.introInter.show();
      await kit.leaveAndReturn(away: 500);
      expect(shown(kit), 0);
    });

    adTest('after a click on an ad', (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn(overAds: true);
      await kit.tester.pumpWidget(MaterialApp(home: MyAds.nativeHome.widget()));
      await kit.wait(100);
      kit.network.views.single.request.onClick();
      await kit.wait(800);
      await kit.leaveAndReturn(away: 60000);
      expect(shown(kit), 0);
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });

    adTest('while a native ad is on the page', (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn();
      await kit.tester.pumpWidget(MaterialApp(home: MyAds.nativeHome.widget()));
      await kit.wait(100);
      await kit.leaveAndReturn();
      expect(shown(kit), 0);
      kit.tester
          .state<NavigatorState>(find.byType(Navigator))
          .push<void>(MaterialPageRoute(builder: (_) => const Text('page')));
      await kit.wait(1000);
      await kit.leaveAndReturn();
      expect(shown(kit), 1, reason: 'the page on top has no ad');
    });

    adTest('but not with overAds: then it shows over a native ad too',
        (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn(overAds: true);
      await kit.tester.pumpWidget(MaterialApp(home: MyAds.nativeHome.widget()));
      await kit.wait(100);
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });
  });

  group('external', () {
    Future<Kit> home(Kit kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn();
      await kit.wait(100);
      return kit;
    }

    adTest('camera: the app is back before the picture is', (kit) async {
      await home(kit);
      final picture = Completer<String>();
      final result = Ads.external(() => picture.future);
      await kit.wait(700);
      await kit.leaveAndReturn(away: 20000);
      picture.complete('photo');
      expect(await result, 'photo');
      await kit.wait(100);
      expect(shown(kit), 0);
      await kit.leaveAndReturn();
      expect(shown(kit), 1, reason: 'the next real return');
    });

    adTest('camera: the picture is back before the app is', (kit) async {
      await home(kit);
      final picture = Completer<void>();
      final result = Ads.external(() => picture.future);
      await kit.wait(700);
      kit.network.front.add(false);
      await kit.wait(20000);
      picture.complete();
      await result;
      await kit.wait(100);
      kit.network.front.add(true);
      await kit.wait(100);
      expect(shown(kit), 0);
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });

    adTest('launchUrl: done before the browser opens', (kit) async {
      await home(kit);
      await Ads.external(() async => true);
      await kit.wait(1500);
      await kit.leaveAndReturn(away: 120000);
      expect(shown(kit), 0);
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });

    adTest('it opened nothing: a return a while later counts', (kit) async {
      await home(kit);
      await Ads.external(() async => false);
      await kit.wait(6000);
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });

    adTest('it threw: the error goes to the app and ads go on', (kit) async {
      await home(kit);
      await expectLater(
        Ads.external<void>(() => throw StateError('no camera')),
        throwsStateError,
      );
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });

    adTest('two at once', (kit) async {
      await home(kit);
      final first = Completer<void>();
      final second = Completer<void>();
      final done = [
        Ads.external(() => first.future),
        Ads.external(() => second.future),
      ];
      await kit.wait(100);
      kit.network.front.add(false);
      first.complete();
      await kit.wait(1000);
      kit.network.front.add(true);
      second.complete();
      await Future.wait(done);
      await kit.wait(100);
      expect(shown(kit), 0);
    });
  });

  group('loader: requested when the user is back', () {
    adTest('no request before, one per return, none left over', (kit) async {
      await kit.init();
      MyAds.comeBack.showOnReturn(loader: true);
      await kit.wait(5000);
      expect(kit.requests, 0);
      for (var i = 1; i <= 3; i++) {
        kit.network.delay = const Duration(seconds: 3);
        kit.loader.clear();
        kit.network.front.add(false);
        await kit.wait(1000);
        expect(kit.requests, i - 1, reason: 'not when the user leaves');
        kit.network.front.add(true);
        await kit.wait(1000);
        expect(kit.loader, [true]);
        expect(shown(kit), i - 1);
        await kit.wait(3000);
        expect(kit.loader, [true, false]);
        expect(shown(kit), i);
        kit.network.open.close();
        await kit.wait(5000);
        expect(kit.requests, i);
      }
    });

    adTest('no ad: the loader goes away', (kit) async {
      await kit.init();
      kit.network.empty.add('comeBack');
      MyAds.comeBack.showOnReturn(loader: true);
      await kit.leaveAndReturn();
      await kit.wait(1000);
      expect(kit.loader, [true, false]);
      expect(shown(kit), 0);
      kit.network.empty.clear();
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });

    adTest('too slow: no late ad, the next return shows it at once',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 15);
      MyAds.comeBack.showOnReturn(loader: true);
      await kit.leaveAndReturn();
      await kit.wait(20000);
      expect(kit.loader, [true, false]);
      expect(shown(kit), 0);
      kit.loader.clear();
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
      expect(kit.loader, isEmpty);
      expect(kit.requests, 1);
    });

    adTest('the user leaves again: nothing opens behind their back',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 3);
      MyAds.comeBack.showOnReturn(loader: true);
      await kit.leaveAndReturn();
      kit.network.front.add(false);
      await kit.wait(6000);
      expect(kit.loader, [true, false]);
      expect(shown(kit), 0);
      kit.network.front.add(true);
      await kit.wait(200);
      expect(shown(kit), 1);
      expect(kit.requests, 1);
    });

    adTest('away and back while the loader is open: one ad', (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 3);
      MyAds.comeBack.showOnReturn(loader: true);
      await kit.leaveAndReturn();
      await kit.leaveAndReturn(away: 300);
      await kit.wait(6000);
      expect(kit.loader, [true, false]);
      expect(shown(kit), 1);
      expect(kit.requests, 1);
    });

    adTest('the same place on the splash, left during its pause', (kit) async {
      await kit.init();
      kit.network.empty.add('comeBack');
      MyAds.comeBack.showOnReturn(loader: true);
      Ads.showSplash([MyAds.comeBack], then: () {}, minSec: 5);
      await kit.wait(200);
      await kit.leaveAndReturn();
      await kit.wait(6000);
      kit.network.empty.clear();
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });

    adTest('no loader and no request when no ad may show', (kit) async {
      var paywall = false;
      await kit.init(skipAppOpen: () => paywall);
      MyAds.comeBack.showOnReturn(loader: true);
      await Ads.external(() => kit.leaveAndReturn());
      await kit.wait(6000);
      paywall = true;
      await kit.leaveAndReturn();
      paywall = false;
      kit.online = false;
      await kit.leaveAndReturn();
      kit.online = true;
      await kit.buy();
      await kit.leaveAndReturn();
      expect(kit.requests, 0);
      expect(kit.loader, isEmpty);
    });

    adTest('an app without onLoading: loaded ahead as usual', (kit) async {
      await Ads.init(
        values: json(),
        isPremium: () => false,
        testMode: false,
        log: kit.log.add,
      );
      MyAds.comeBack.showOnReturn(loader: true);
      await kit.wait(100);
      expect(kit.requests, 1);
      expect(kit.log.join(), contains('no onLoading'));
      await kit.leaveAndReturn();
      expect(shown(kit), 1);
    });
  });

  adTest('Ads.showing follows every full-screen ad', (kit) async {
    await kit.init();
    final seen = <bool>[];
    Ads.showing.addListener(() => seen.add(Ads.showing.value));
    MyAds.comeBack.showOnReturn();
    await kit.wait(100);
    await kit.leaveAndReturn();
    kit.network.open.close();
    await kit.wait(100);
    expect(seen, [true, false]);
  });
}
