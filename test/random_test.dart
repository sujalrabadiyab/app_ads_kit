import 'dart:math';

import 'package:app_ads_kit/app_ads_kit.dart';
// Its replacement needs a newer Flutter than this package.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_network.dart';

/// Everything at once and in any order. Whatever happens: no crash, no second
/// request for the same ad, nothing for a premium user, `then` runs once per
/// call and not at all for a second tap, every `Ads.closed` completes, and no
/// place is stuck at the end.
void main() {
  const reward = RewardedPlace('rewardCoins');
  const banner = BannerPlace('bannerInfo');
  const screens = [MyAds.interOpen, MyAds.introInter, MyAds.comeBack];
  const natives = [MyAds.nativeHome, MyAds.nativeFirst];

  for (var seed = 0; seed < 40; seed++) {
    adTest('seed $seed', (kit) async {
      final random = Random(seed);
      final network = kit.network;
      T any<T>(List<T> list) => list[random.nextInt(list.length)];
      Duration upTo(int ms) => Duration(milliseconds: random.nextInt(ms + 1));

      Widget page() => MaterialApp(
            home: SingleChildScrollView(
              child: Column(children: [
                for (var i = random.nextInt(5); i > 0; i--)
                  any<Widget Function()>([
                    any(natives).widget,
                    () => any(natives).widget(radius: 5, height: 99),
                    banner.widget,
                    () => const SizedBox(height: 3),
                  ])(),
              ]),
            ),
          );

      var calls = 0;
      var went = 0;
      void show() {
        calls++;
        final lines = kit.log.length;
        if (random.nextInt(4) == 0) {
          reward.show().then((_) => went++);
        } else if (random.nextInt(4) == 0) {
          Ads.showFirst([any(screens), any(screens)], then: () => went++);
        } else {
          any(screens).show(then: () => went++, wait: random.nextBool());
        }
        // A second tap is ignored: its `then` must not run. The future of a
        // rewarded ad completes for every call.
        if (kit.log.skip(lines).any((line) =>
            line.contains(': ignored,') && !line.startsWith(reward.key))) {
          calls--;
        }
      }

      var waiting = 0;
      var away = false;
      var boughtAt = 0;
      final steps = <void Function()>[
        show,
        show,
        () => any<AdPlace>([...screens, ...natives, banner, reward]).load(),
        () => kit.online = random.nextInt(4) > 0,
        () => network.delay = upTo(12000),
        () => network.act = any([Act.stay, Act.stay, ...Act.values]),
        () => network.empty.clear(),
        () => network.empty.add(any(json().keys.toList())),
        () {
          for (final ad in network.fullScreens.toList()) {
            if (ad.isOpen) ad.close();
          }
        },
        () => network.front.add(away = !away),
        () {
          waiting++;
          Ads.closed.then((_) => waiting--);
        },
        () => Ads.external(() => Future<void>.delayed(upTo(3000))),
        () => MyAds.comeBack.showOnReturn(
            overAds: random.nextBool(), loader: random.nextBool()),
        () {
          kit.premium = !kit.premium;
          kit.premiumChanges.add(kit.premium);
          boughtAt = kit.requests;
        },
        () => any<FullScreenPlace>(screens).resetCount(),
      ];

      kit.init(isOnline: () async {
        final answer = kit.online;
        await Future<void>.delayed(upTo(300));
        return answer;
      });
      for (var step = 0; step < 120; step++) {
        if (random.nextInt(5) == 0) {
          await kit.tester.pumpWidget(page());
        } else {
          any(steps)();
        }
        await kit.tester.pump();
        await kit.wait(any([0, 0, 50, 300, 1500, 9000]));
        expect(kit.tester.takeException(), isNull);
        expect(network.askedTwice, isEmpty);
        if (kit.premium) {
          expect(kit.requests, boughtAt, reason: 'premium: no request');
          expect(find.textContaining('ad '), findsNothing);
        }
      }

      // Calm down: everything works again.
      if (kit.premium) await kit.buy(false);
      if (away) network.front.add(true);
      kit.online = true;
      network
        ..delay = Duration.zero
        ..act = Act.close
        ..empty.clear();
      for (final ad in network.fullScreens.toList()) {
        if (ad.isOpen) ad.close();
      }
      await kit.wait(120000);
      expect(went, calls, reason: 'then: once per call');
      expect(waiting, 0, reason: 'Ads.closed always completes');
      for (final (key, show) in <(String, void Function())>[
        for (final place in screens)
          (place.key, () => (place..resetCount()).show()),
        (reward.key, reward.show),
      ]) {
        final before = network.count('show $key');
        show();
        await kit.wait(2000);
        expect(network.count('show $key'), before + 1, reason: '$key is stuck');
      }
      for (final place in natives) {
        await kit.tester.pumpWidget(MaterialApp(home: place.widget()));
        await kit.wait(1000);
        expect(find.text('ad ${place.key}'), findsOneWidget,
            reason: '${place.key} is stuck');
      }
    });
  }
}
