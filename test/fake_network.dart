import 'dart:async';

import 'package:app_ads_kit/app_ads_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The ads of the app in these tests. An app has a list like this one.
abstract final class MyAds {
  static const splashAppOpen = AppOpenPlace('splashAppOpen');
  static const splashInter = InterstitialPlace('splashInter');
  static const splash = [splashAppOpen, splashInter];

  static const introAppOpen = AppOpenPlace('introAppOpen');
  static const introInter = InterstitialPlace('introInter');
  static const intro = [introAppOpen, introInter];

  static const comeBack = AppOpenPlace('comeBack');
  static const interOpen = InterstitialPlace(
    'interOpen',
    enabledBy: 'showHomeAds',
    every: 2,
    everyFlag: 'everySecond',
  );

  static const nativeFirst =
      NativePlace('nativeFirst', enabledBy: 'showFirstAds');
  static const nativeSecond =
      NativePlace('nativeSecond', enabledBy: 'showFirstAds');
  static const nativeFull =
      NativePlace('nativeFull', size: NativeSize.full, waitSec: 3);
  static const nativeHome = NativePlace(
    'nativeHome',
    size: NativeSize.small,
    enabledBy: 'showHomeAds',
  );
}

/// What a full-screen ad does after `show`.
enum Act {
  /// Appears and stays until the test calls `close()`.
  stay,

  /// Appears and is closed at once.
  close,

  /// The SDK reports that it could not be shown.
  fail,

  /// The SDK never says anything.
  silent,

  /// The SDK throws.
  crash,
}

/// An ad network without an SDK. [log] tells what it was asked, in order.
class FakeNetwork implements AdAdapter {
  final List<String> log = [];

  Duration delay = Duration.zero;
  Act act = Act.stay;

  /// Unit ids without an ad, and unit ids that never answer.
  final Set<String> empty = {};
  final Set<String> dead = {};

  bool allowed = true;
  bool privacy = false;
  Object? startError;
  Completer<void>? startGate;
  final StreamController<bool> front = StreamController.broadcast(sync: true);

  final List<AdLoad> requests = [];
  final List<FakeFullScreen> fullScreens = [];
  final List<FakeView> views = [];

  /// Height the next native or banner asks for.
  double? viewHeight;

  int count(String entry) => log.where((e) => e == entry).length;

  /// Units that were asked for while the request before was still running.
  final Set<String> askedTwice = {};
  final Set<String> _running = {};

  FakeFullScreen get open => fullScreens.lastWhere((ad) => ad.isOpen);

  @override
  Future<bool> start({
    required bool consent,
    required bool testGdpr,
    required List<String> testDevices,
  }) async {
    log.add('start consent:$consent gdpr:$testGdpr devices:$testDevices');
    if (startError != null) throw startError!;
    await startGate?.future;
    return allowed;
  }

  @override
  Future<bool> privacyOptionsRequired() async => privacy;

  @override
  Future<bool> showPrivacyOptions() async {
    log.add('privacy form');
    if (startError != null) throw startError!;
    return allowed;
  }

  Future<void> _answer(AdLoad ad) async {
    log.add('load ${ad.name}');
    requests.add(ad);
    if (dead.contains(ad.name)) await Completer<void>().future;
    if (!_running.add(ad.name)) askedTwice.add(ad.name);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    _running.remove(ad.name);
    if (empty.contains(ad.name)) throw '3: No fill.';
  }

  @override
  Future<FullScreenAd> loadFullScreen(AdLoad ad) async {
    await _answer(ad);
    final result = FakeFullScreen(this, ad);
    fullScreens.add(result);
    return result;
  }

  @override
  Future<ViewAd> loadView(AdLoad ad) async {
    await _answer(ad);
    final result = FakeView(this, ad, viewHeight);
    views.add(result);
    return result;
  }

  @override
  Stream<bool> get appState {
    log.add('listen');
    return front.stream;
  }
}

extension on AdLoad {
  /// The ids of the tests are `ca-app-pub-1/<name of the place>`.
  String get name => unitId.split('/').last;
}

class FakeFullScreen implements FullScreenAd {
  FakeFullScreen(this._network, this.request);

  final FakeNetwork _network;
  final AdLoad request;
  late void Function(AdEvent event) _onEvent;
  bool isOpen = false;
  bool disposed = false;

  @override
  void show(void Function(AdEvent event) onEvent) {
    _onEvent = onEvent;
    _network.log.add('show ${request.name}');
    switch (_network.act) {
      case Act.crash:
        throw StateError('no activity');
      case Act.silent:
        return;
      case Act.fail:
        onEvent(AdEvent.failed);
      case Act.stay || Act.close:
        isOpen = true;
        onEvent(AdEvent.shown);
        onEvent(AdEvent.impression);
        request.onPaid(1.5, 'USD', 'precise');
        if (_network.act == Act.close) close();
    }
  }

  void earn() => _onEvent(AdEvent.rewarded);

  void close() {
    isOpen = false;
    _onEvent(AdEvent.closed);
  }

  @override
  void dispose() {
    if (disposed) throw StateError('disposed twice');
    disposed = true;
    _network.log.add('dispose ${request.name}');
  }
}

class FakeView implements ViewAd {
  FakeView(this._network, this.request, this.height);

  final FakeNetwork _network;
  final AdLoad request;
  bool disposed = false;
  int mounted = 0;

  @override
  final double? height;

  @override
  Widget build() => _FakeAdWidget(this);

  @override
  void dispose() {
    if (disposed) throw StateError('disposed twice');
    disposed = true;
    _network.log.add('dispose ${request.name}');
  }
}

/// As strict as Google's `AdWidget`: an ad in two widgets at once, or one that
/// was disposed, is an error.
class _FakeAdWidget extends StatefulWidget {
  const _FakeAdWidget(this.ad);

  final FakeView ad;

  @override
  State<_FakeAdWidget> createState() => _FakeAdWidgetState();
}

class _FakeAdWidgetState extends State<_FakeAdWidget> {
  late final bool _twice = widget.ad.mounted > 0;

  @override
  void initState() {
    super.initState();
    _twice;
    widget.ad.mounted++;
  }

  @override
  void dispose() {
    widget.ad.mounted--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_twice) throw FlutterError('This AdWidget is already in the tree');
    if (widget.ad.disposed) throw FlutterError('This ad is disposed');
    return Text('ad ${widget.ad.request.name}');
  }
}

/// The values of the tests: every place on, with a readable ad unit id.
Map<String, dynamic> json([Map<String, dynamic> change = const {}]) => {
      for (final key in [
        'splashAppOpen',
        'splashInter',
        'introAppOpen',
        'introInter',
        'comeBack',
        'interOpen',
        'nativeFirst',
        'nativeSecond',
        'nativeFull',
        'nativeHome',
        'rewardCoins',
        'bannerInfo',
      ])
        key: 'ca-app-pub-1/$key',
      ...change,
    };

/// What a test needs at hand.
class Kit {
  Kit(this.tester) : network = FakeNetwork();

  final WidgetTester tester;
  final FakeNetwork network;
  final List<String> log = [];
  final List<bool> loader = [];
  final List<RevenueEvent> paid = [];
  final StreamController<bool> premiumChanges =
      StreamController.broadcast(sync: true);
  bool premium = false;
  bool online = true;

  Future<void> init({
    Map<String, dynamic>? values,
    Future<bool> Function()? isOnline,
    bool testMode = false,
    bool Function()? skipAppOpen,
    Widget Function(NativeSize size)? nativeLoading,
    void Function(bool show)? onLoading,
    FutureOr<void> Function(RevenueEvent event)? onRevenue,
  }) =>
      Ads.init(
        values: values ?? json(),
        isPremium: () => premium,
        premiumChanges: [premiumChanges.stream],
        isOnline: isOnline ?? () async => online,
        skipAppOpen: skipAppOpen,
        nativeLoading: nativeLoading,
        onLoading: onLoading ?? loader.add,
        onRevenue: onRevenue ?? paid.add,
        testMode: testMode,
        log: log.add,
      );

  Future<void> buy([bool value = true]) async {
    premium = value;
    premiumChanges.add(value);
    await wait(50);
  }

  Future<void> wait(int ms) async {
    // In steps, so that frames, timers and futures follow each other as they
    // do in an app.
    var left = ms;
    final step = ms > 20000 ? ms ~/ 20 : 50;
    while (left > 0) {
      await tester.pump(Duration(milliseconds: left < step ? left : step));
      left -= step;
    }
  }

  /// The user leaves the app and comes back.
  Future<void> leaveAndReturn({int away = 1000}) async {
    network.front.add(false);
    await wait(away);
    network.front.add(true);
    await wait(100);
  }

  int get requests => network.requests.length;
}

/// A test with a fake network, a fake clock and an empty phone memory.
void adTest(String name, Future<void> Function(Kit kit) body) {
  testWidgets(name, (tester) async {
    SharedPreferences.setMockInitialValues({});
    final kit = Kit(tester);
    Ads.useAdapter(kit.network, clock: tester.binding.clock.now);
    await body(kit);
    // Let what is still running come to an end.
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(minutes: 2));
      for (final ad in kit.network.fullScreens) {
        if (ad.isOpen) ad.close();
      }
    }
    await tester.pump(const Duration(minutes: 2));
  });
}
