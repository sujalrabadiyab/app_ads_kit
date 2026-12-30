import 'package:app_ads_kit/app_ads_kit.dart';
import 'package:app_ads_kit/src/ad_view.dart';
// Its replacement needs a newer Flutter than this package.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_network.dart';

/// Native ads and banners on the screen.
void main() {
  const banner = BannerPlace('bannerInfo');
  const home = MyAds.nativeHome;

  Finder adOf(AdPlace place) => find.text('ad ${place.key}');
  final box = find.descendant(
    of: find.byType(AdView),
    matching: find.byType(Container),
  );

  Future<void> show(Kit kit, Widget child) async {
    await kit.tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
    await kit.wait(100);
  }

  group('requests', () {
    adTest('the widget loads by itself, once', (kit) async {
      await kit.init();
      await show(kit, home.widget());
      expect(adOf(home), findsOneWidget);
      await show(kit, home.widget());
      expect(kit.requests, 1);
    });

    adTest('an ad loaded ahead of time is used, no second request',
        (kit) async {
      await kit.init();
      await home.load();
      await show(kit, home.widget());
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 1);
    });

    adTest('the widget comes while the ad loads: still one request',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 1);
      home.load();
      await kit.wait(300);
      await show(kit, home.widget());
      expect(adOf(home), findsNothing);
      await kit.wait(1000);
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 1);
    });

    adTest('it failed a moment ago: the widget does not ask again',
        (kit) async {
      await kit.init();
      kit.network.empty.add('nativeHome');
      await home.load();
      await show(kit, home.widget());
      expect(kit.requests, 1);
      expect(kit.tester.getSize(find.byType(AdView)).height, 0);
    });

    adTest('it was offline: the next widget asks at once', (kit) async {
      await kit.init();
      kit.online = false;
      await show(kit, home.widget());
      expect(kit.requests, 0);
      kit.online = true;
      await show(kit, const SizedBox());
      await show(kit, home.widget());
      expect(adOf(home), findsOneWidget);
    });

    adTest('later the same widget asks again', (kit) async {
      await kit.init();
      kit.network.empty.add('nativeHome');
      await show(kit, home.widget());
      await show(kit, const SizedBox());
      kit.network.empty.clear();
      await kit.wait(31000);
      await show(kit, home.widget());
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 2);
    });

    adTest('the page was left before the ad came: the next page gets it',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 1);
      await show(kit, home.widget());
      await show(kit, const SizedBox());
      await kit.wait(1500);
      expect(kit.network.views.single.disposed, isFalse);
      await show(kit, home.widget());
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 1);
    });

    adTest('an ad that waited more than an hour is replaced', (kit) async {
      await kit.init();
      await home.load();
      await kit.wait(61 * 60 * 1000);
      await show(kit, home.widget());
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 2);
      expect(kit.network.views.first.disposed, isTrue);
    });

    adTest('an ad on the screen stays, however old', (kit) async {
      await kit.init();
      await show(kit, home.widget());
      await kit.wait(3 * 60 * 60 * 1000);
      expect(await home.load(), isTrue);
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 1);
    });

    adTest('the widget is there before Ads.init', (kit) async {
      await show(kit, home.widget());
      expect(kit.requests, 0);
      expect(kit.tester.getSize(find.byType(AdView)).height, 0);
      await kit.init();
      await kit.wait(100);
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 1);
    });
  });

  group('one ad, many widgets', () {
    adTest('the ad is disposed when its page is gone', (kit) async {
      await kit.init();
      await show(kit, home.widget());
      expect(kit.network.views.single.disposed, isFalse);
      await show(kit, const SizedBox());
      expect(kit.network.views.single.disposed, isTrue);
      await show(kit, home.widget());
      expect(kit.requests, 2, reason: 'a new visit, a new ad');
    });

    adTest('swiped away and back in a PageView: the same ad', (kit) async {
      await kit.init();
      await show(
        kit,
        PageView(children: [
          const Text('one'),
          MyAds.nativeFull.widget(),
          const Text('two'),
          const Text('three'),
        ]),
      );
      final pages = find.byType(PageView);
      for (final step in [-1, -1, -1, 1, 1]) {
        await kit.tester.drag(pages, Offset(step * 600.0, 0));
        await kit.wait(1000);
      }
      expect(adOf(MyAds.nativeFull), findsOneWidget);
      expect(kit.requests, 1);
      expect(kit.network.views.single.disposed, isFalse);
      await show(kit, const SizedBox());
      expect(kit.network.views.single.disposed, isTrue);
    });

    adTest('one widget, two places: the second ad after the first choice',
        (kit) async {
      await kit.init();
      MyAds.nativeFirst.load();
      MyAds.nativeSecond.load();
      await kit.wait(100);
      final chosen = ValueNotifier(false);
      await show(
        kit,
        ValueListenableBuilder(
          valueListenable: chosen,
          builder: (_, value, __) =>
              (value ? MyAds.nativeSecond : MyAds.nativeFirst).widget(),
        ),
      );
      expect(adOf(MyAds.nativeFirst), findsOneWidget);
      chosen.value = true;
      await kit.tester.pump();
      expect(adOf(MyAds.nativeSecond), findsOneWidget, reason: 'at once');
      expect(adOf(MyAds.nativeFirst), findsNothing);
      await kit.wait(100);
      expect(kit.requests, 2);
      expect(kit.network.views.map((ad) => ad.disposed), [true, false]);
    });

    adTest('the same place on two pages: the newest shows it, then the old one',
        (kit) async {
      await kit.init();
      await show(kit, home.widget());
      final navigator =
          kit.tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push<void>(
        MaterialPageRoute(builder: (_) => Scaffold(body: home.widget())),
      );
      await kit.wait(1000);
      expect(adOf(home), findsOneWidget);
      expect(kit.network.views.single.mounted, 1);
      navigator.pop();
      await kit.wait(1000);
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 1);
      expect(kit.network.views.single.disposed, isFalse);
    });

    adTest('a list: each row has its own ad', (kit) async {
      await kit.init();
      await show(
        kit,
        ListView(children: [
          for (var row = 0; row < 3; row++) home.at(row).widget(),
        ]),
      );
      expect(adOf(home), findsNWidgets(3));
      expect(kit.requests, 3);
      await show(
        kit,
        ListView(children: [
          for (var row = 0; row < 3; row++) home.at(row).widget(),
        ]),
      );
      expect(kit.requests, 3, reason: 'a rebuild asks for nothing');
    });

    /// A list with an ad on every row, far longer than the screen.
    Future<void> longList(Kit kit) async {
      await kit.init();
      await show(
        kit,
        ListView.builder(
          itemCount: 60,
          itemBuilder: (_, row) => Column(children: [
            home.at(row).widget(),
            SizedBox(height: 500, child: Text('row $row')),
          ]),
        ),
      );
    }

    adTest('a long list: the newest ads stay loaded, the others are disposed',
        (kit) async {
      await longList(kit);
      final list = find.byType(ListView);
      for (var i = 0; i < 20; i++) {
        await kit.tester.drag(list, const Offset(0, -640));
        await kit.wait(200);
        expect(kit.network.views.where((ad) => !ad.disposed).length,
            lessThanOrEqualTo(7));
      }
      final requests = kit.requests;
      expect(requests, greaterThan(15));
      for (var i = 0; i < 3; i++) {
        await kit.tester.drag(list, const Offset(0, 640));
        await kit.wait(200);
      }
      expect(kit.requests, requests, reason: 'a look back asks for nothing');
      await show(kit, const SizedBox());
      expect(kit.network.views.every((ad) => ad.disposed), isTrue);
    });

    adTest('a list that flies by asks for no ads until it slows down',
        (kit) async {
      await longList(kit);
      int row() => int.parse(kit.tester
          .widget<Text>(find.textContaining('row ').last)
          .data!
          .substring(4));
      await kit.tester
          .fling(find.byType(ListView), const Offset(0, -900), 9000);
      await kit.wait(50); // the finger has left the screen
      final before = kit.requests;
      final first = row();
      await kit.wait(400);
      expect(row(), greaterThan(first + 3));
      expect(kit.requests, before, reason: 'nobody can see these ads');
      await kit.wait(8000);
      expect(kit.requests, greaterThan(before));
      expect(kit.requests, lessThan(row() - 2));
      expect(adOf(home), findsWidgets, reason: 'where it stopped');
    });

    adTest('one ad id in two sizes: two ads, each in its own layout',
        (kit) async {
      await kit.init();
      const big = NativePlace('nativeHome');
      await show(kit, Column(children: [home.widget(), big.widget()]));
      expect(adOf(home), findsNWidgets(2));
      expect(kit.network.requests.map((ad) => ad.factoryId),
          ['smallNativeAds', 'bigNativeAds']);
    });

    adTest('twice on one page: no crash, no second request', (kit) async {
      await kit.init();
      await show(kit, Column(children: [home.widget(), home.widget()]));
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 1);
    });

    adTest('the page is replaced by another page with the same place',
        (kit) async {
      await kit.init();
      await show(kit, Center(key: const Key('a'), child: home.widget()));
      await show(kit, Center(key: const Key('b'), child: home.widget()));
      expect(adOf(home), findsOneWidget);
      expect(kit.network.views.where((ad) => !ad.disposed), hasLength(1));
    });
  });

  group('premium', () {
    adTest('the ad leaves the screen at the moment of the purchase',
        (kit) async {
      await kit.init();
      await show(kit, home.widget(margin: const EdgeInsets.only(top: 10)));
      await kit.buy();
      expect(adOf(home), findsNothing);
      expect(kit.tester.getSize(find.byType(AdView)).height, 0);
      expect(kit.network.views.single.disposed, isTrue);
      await show(kit, home.widget());
      expect(kit.requests, 1, reason: 'nothing is requested any more');
    });

    adTest('premium ends: the ad comes back by itself', (kit) async {
      kit.premium = true;
      await kit.init();
      await show(kit, home.widget());
      expect(kit.requests, 0);
      await kit.buy(false);
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 1);
    });

    adTest('bought while the ad loads: it never shows', (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 1);
      await show(kit, home.widget());
      await kit.buy();
      await kit.wait(2000);
      expect(adOf(home), findsNothing);
      expect(kit.network.views.single.disposed, isTrue);
    });

    adTest('bought and lost again while the ad loads: one request',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 1);
      await show(kit, home.widget());
      await kit.buy();
      await kit.buy(false);
      await kit.wait(2000);
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 1);
    });
  });

  group('room on the page', () {
    for (final (name, prepare) in <(String, void Function(Kit))>[
      ('it failed', (kit) => kit.network.empty.add('nativeHome')),
      ('the user is premium', (kit) => kit.premium = true),
      ('the user is offline', (kit) => kit.online = false),
      ('no consent', (kit) => kit.network.allowed = false),
    ]) {
      adTest('none at all, margin included, when $name', (kit) async {
        prepare(kit);
        await kit.init();
        await show(
          kit,
          Column(children: [home.widget(margin: const EdgeInsets.all(20))]),
        );
        expect(kit.tester.getSize(find.byType(AdView)).height, 0);
      });
    }

    adTest('the same while it loads and after it came: nothing jumps',
        (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 1);
      for (final place in [home, MyAds.nativeFirst]) {
        await show(
            kit,
            Column(key: ValueKey(place), children: [
              place.widget(),
            ]));
        final before = kit.tester.getSize(box.first);
        expect(find.byType(AdPlaceholder), findsOneWidget);
        await kit.wait(1500);
        expect(adOf(place), findsOneWidget);
        expect(find.byType(AdPlaceholder), findsNothing);
        expect(kit.tester.getSize(box.first), before);
      }
    });

    for (final (name, size, small, big) in [
      ('a phone', const Size(411, 914), 180.5, 322.3),
      (
        'a small phone keeps room for the layout',
        const Size(320, 480),
        120.0,
        230.0
      ),
      ('a tablet', const Size(800, 1280), 259.7, 463.8),
    ]) {
      adTest('height on $name', (kit) async {
        kit.tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(kit.tester.view.reset);
        await kit.init();
        await show(kit, Column(children: [home.widget()]));
        expect(kit.tester.getSize(box.first).height, closeTo(small, 0.5));
        expect(kit.tester.getSize(box.first).width, size.width);
        await show(kit, Column(children: [MyAds.nativeFirst.widget()]));
        expect(kit.tester.getSize(box.first).height, closeTo(big, 0.5));
      });
    }

    adTest("Google's template gets the height it needs", (kit) async {
      await kit.init();
      kit.network.viewHeight = 400;
      await show(kit, Column(children: [MyAds.nativeFirst.widget()]));
      expect(kit.tester.getSize(box.first).height, 400);
    });

    adTest('full: the whole page', (kit) async {
      await kit.init();
      await show(kit, MyAds.nativeFull.widget());
      expect(kit.tester.getSize(box.first), const Size(800, 600));
    });

    adTest('your own height, margin, background and loading look', (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 1);
      await show(
        kit,
        Column(children: [
          home.widget(
            height: 99,
            margin: const EdgeInsets.only(top: 7),
            background: Colors.red,
            loading: const Text('my shimmer'),
          ),
        ]),
      );
      expect(find.text('my shimmer'), findsOneWidget);
      expect(kit.tester.getSize(find.byType(AdView)).height, 106);
      expect(kit.tester.widget<Container>(box.first).color, Colors.red);
    });

    adTest('one shimmer for all native ads', (kit) async {
      await kit.init(nativeLoading: (size) => Text('shimmer ${size.name}'));
      kit.network.delay = const Duration(seconds: 1);
      await show(kit, Column(children: [home.widget(), banner.widget()]));
      expect(find.text('shimmer small'), findsOneWidget);
    });

    adTest('the background is nativeBGColor', (kit) async {
      await kit.init(values: json({'nativeBGColor': '#80112233'}));
      await show(kit, home.widget());
      expect(kit.tester.widget<Container>(box.first).color,
          const Color(0x80112233));
    });

    adTest('radius: round corners', (kit) async {
      await kit.init();
      ClipRRect clip() => kit.tester.widget(
          find.ancestor(of: adOf(home), matching: find.byType(ClipRRect)));
      await show(kit, home.widget());
      expect(clip().clipBehavior, Clip.none);
      await show(kit, home.widget(radius: 20));
      expect(clip().clipBehavior, Clip.antiAlias);
      expect(clip().borderRadius, BorderRadius.circular(20));
    });

    adTest('the look may change while the ad is on the screen', (kit) async {
      await kit.init();
      for (final widget in [
        home.widget(),
        home.widget(margin: const EdgeInsets.all(5), radius: 9, height: 200),
        home.widget(background: Colors.red),
        home.widget(),
      ]) {
        await show(kit, widget);
        expect(kit.tester.takeException(), isNull);
        expect(adOf(home), findsOneWidget);
      }
      expect(kit.requests, 1);
    });

    adTest('the built-in look fits every size, also tiny ones', (kit) async {
      await kit.init();
      kit.network.delay = const Duration(seconds: 30);
      for (final height in [1.0, 40.0, 90.0, 600.0]) {
        for (final place in [home, MyAds.nativeFirst, MyAds.nativeFull]) {
          await show(kit, Column(children: [place.widget(height: height)]));
          expect(kit.tester.takeException(), isNull);
        }
      }
    });
  });

  group('banner', () {
    adTest('keeps 60 px while it loads, then its own height', (kit) async {
      await kit.init();
      kit.network
        ..delay = const Duration(seconds: 1)
        ..viewHeight = 64;
      await show(kit, Column(children: [banner.widget()]));
      expect(kit.tester.getSize(box.first).height, 60);
      expect(find.byType(AdPlaceholder), findsNothing);
      await kit.wait(1500);
      expect(adOf(banner), findsOneWidget);
      expect(kit.tester.getSize(box.first).height, 64);
      expect(kit.network.requests.single.type, AdType.banner);
      expect(kit.network.requests.single.collapsible, isFalse);
    });

    adTest('is gone when it failed', (kit) async {
      await kit.init();
      kit.network.empty.add('bannerInfo');
      await show(kit, Column(children: [banner.widget()]));
      expect(kit.tester.getSize(find.byType(AdView)).height, 0);
    });

    adTest('collapsible', (kit) async {
      await kit.init();
      const fold = BannerPlace('bannerInfo', collapsible: true);
      await show(kit, fold.widget());
      expect(kit.network.requests.single.collapsible, isTrue);
    });
  });

  group('rebuilds', () {
    adTest('a change while widgets are being built does not crash',
        (kit) async {
      await kit.init();
      await show(kit, home.widget());
      await show(
        kit,
        Column(children: [
          home.widget(),
          Builder(builder: (_) {
            kit.premium = true;
            Ads.premiumChanged();
            return const SizedBox();
          }),
        ]),
      );
      expect(kit.tester.takeException(), isNull);
      expect(adOf(home), findsNothing);
      expect(kit.network.views.first.disposed, isTrue);
    });

    adTest('many rebuilds of the page: the ad is left alone', (kit) async {
      await kit.init();
      final tick = ValueNotifier(0);
      await show(
        kit,
        ValueListenableBuilder(
          valueListenable: tick,
          builder: (_, value, __) =>
              Column(children: [Text('$value'), home.widget()]),
        ),
      );
      for (var i = 0; i < 20; i++) {
        tick.value++;
        await kit.tester.pump();
      }
      expect(adOf(home), findsOneWidget);
      expect(kit.requests, 1);
    });
  });
}
