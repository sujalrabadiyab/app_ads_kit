import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ad_view.dart';
import 'adapter.dart';
import 'google_adapter.dart';
import 'places.dart';

/// The engine behind `Ads` and every place.
AdsEngine engine = AdsEngine(GoogleAdAdapter());

/// Google's public test ad units, Android and iOS.
const _testUnits = {
  AdType.appOpen: ('9257395921', '5575463023'),
  AdType.interstitial: ('1033173712', '4411468910'),
  AdType.rewarded: ('5224354917', '1712485313'),
  AdType.rewardedInterstitial: ('5354046379', '6978759866'),
  AdType.native: ('2247696110', '3986624511'),
  AdType.banner: ('9214589741', '2435281174'),
};

/// The look of native ads: their background, the loading look and Google's
/// template. A colour with the same name in the values replaces it.
const _defaultColors = {
  'nativeBGColor': '#342F38',
  'headerTextColor': '#FFFFFF',
  'bodyTextColor': '#FFFFFF',
  'btnBgColor': '#6F34FF',
  'btnTextColor': '#FFFFFF',
};

/// One paid event, ready for Firebase Analytics:
/// `logEvent(name: e.event, parameters: e.params)`.
///
/// AdMob linked to Firebase already reports `ad_impression` by itself. Send only
/// what is not covered there, or the revenue counts twice.
class RevenueEvent {
  const RevenueEvent({
    required this.place,
    required this.type,
    required this.unitId,
    required this.value,
    required this.currency,
    required this.precision,
  });

  /// The key of the place.
  final String place;
  final AdType type;

  /// The id in the values, also when a test ad was shown.
  final String unitId;
  final double value;
  final String currency;
  final String precision;

  String get event => 'ad_impression';

  Map<String, Object> get params => {
        'ad_platform': 'AdMob',
        'ad_format': type.name,
        'ad_unit_name': place,
        'value': value,
        'currency': currency,
        'precision_type': precision,
      };

  @override
  String toString() => '$place $value $currency ($precision)';
}

void _afterFrame(VoidCallback run) => WidgetsBinding.instance
  ..addPostFrameCallback((_) => run())
  ..ensureVisualUpdate();

/// The ad of one place, and the widgets that want to show it.
class AdSlot {
  AdSlot(this._engine, this.place);

  final AdsEngine _engine;
  final AdPlace place;

  LoadedAd? ad;
  DateTime? loadedAt;
  DateTime? failedAt;
  DateTime? shownAt;
  Future<bool>? loading;

  /// Calls of `show`, for `every`.
  int count = 0;

  /// A widget has drawn the ad.
  bool seen = false;

  /// The newest is the last. Only [owner] draws the ad.
  final List<AdViewState> views = [];
  AdViewState? owner;

  /// Google: an app open ad is good for 4 hours, the others for 1. An ad that
  /// is already on the screen stays.
  bool get isReady =>
      ad != null &&
      (seen ||
          _engine.now().difference(loadedAt!).inMinutes <
              (place.type == AdType.appOpen ? 235 : 55));

  void attach(AdViewState view) {
    if (!isReady) drop(); // it waited too long to be shown
    views.add(view);
    owner ??= view;
    _afterFrame(settle);
  }

  void detach(AdViewState view) {
    views.remove(view);
    if (owner == view) owner = null;
    _afterFrame(settle);
  }

  /// Runs after a frame in which a widget of this place came or went.
  void settle() {
    if (views.isEmpty) {
      if (seen) drop();
      return;
    }
    if (owner != views.last) {
      owner = views.last;
      refresh(); // both widgets in one frame, so the ad moves
    }
    if (ad != null || loading != null) return;
    if (Scrollable.recommendDeferredLoadingForContext(views.last.context)) {
      return _afterFrame(settle); // a list that flies by asks for no ads
    }
    _engine.load(place);
  }

  void refresh() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      return _afterFrame(refresh); // not while widgets are being built
    }
    for (final view in views.toList()) {
      view.refresh();
    }
  }

  void drop() {
    final old = ad;
    ad = null;
    seen = false;
    if (old == null) return;
    if (owner == null) return old.dispose();
    refresh();
    _afterFrame(old.dispose); // its widget has left the tree by then
  }
}

class AdsEngine {
  AdsEngine(this.adapter, {DateTime Function()? clock})
      : now = clock ?? DateTime.now;

  final AdAdapter adapter;
  final DateTime Function() now;

  // What `Ads.init` was given. No values yet: it has not run.
  Map<String, dynamic>? values;
  bool Function() isPremium = () => false;
  Future<bool> Function()? isOnline;
  bool Function()? skipAppOpen;
  FutureOr<void> Function(RevenueEvent event)? onRevenue;
  void Function(bool show)? onLoading;
  Widget Function(NativeSize size)? nativeLoading;
  void Function(String message)? log;
  bool testMode = true;
  bool testGdpr = false;
  bool manageConsent = true;
  List<String> testDevices = const [];

  final ValueNotifier<bool> showing = ValueNotifier(false);
  bool privacyOptionsRequired = false;

  Map<String, String> _colors = _defaultColors;
  final Map<Object, AdSlot> _slots = {};
  List<StreamSubscription<Object?>> _premiumChanges = const [];
  Future<bool>? _start;

  /// Set while a full-screen ad is loading for `show`, or open.
  Completer<void>? _busy;
  bool get busy => _busy != null;
  Future<void> get closed => _busy?.future ?? Future.value();

  /// The place of a `show` after which the app has not gone on yet.
  AdPlace? _asked;

  /// One ad id may be used twice, for example with a small and a big layout.
  AdSlot slot(AdPlace place) {
    final look =
        place is NativePlace ? (place.size, place.factoryId, place.row) : null;
    return _slots
        .putIfAbsent((place.key, place.type, look), () => AdSlot(this, place));
  }

  Color color(String key) => parseColor(_colors[key]!);

  void _log(AdPlace place, String text) => log?.call('$place: $text');

  /// Runs a callback of the app. Its errors never stop the ads or the app.
  Future<void> _call(String name, FutureOr<void> Function() run) async {
    try {
      await run();
    } catch (error) {
      log?.call('$name: $error');
    }
  }

  // ---- start ----------------------------------------------------------------

  Future<void> init(
    Map<String, dynamic> fresh,
    List<Stream<Object?>> premiumChanges,
  ) async {
    _cancelPremium();
    _premiumChanges = [
      for (final change in premiumChanges) change.listen((_) => reload()),
    ];
    values = await _lastValues(fresh);
    final hex = RegExp(r'^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$');
    _colors = {
      for (final MapEntry(:key, value: fallback) in _defaultColors.entries)
        key: hex.hasMatch('${values?[key]}') ? '${values?[key]}' : fallback,
    };
    // A premium user sees no ad, so there is nothing to ask consent for. And
    // without internet nothing can be asked: the first ad does it later.
    if (!isPremium() && await _online()) await _started();
    reload();
  }

  /// Keeps the last values, for a launch on which Firebase gives none.
  Future<Map<String, dynamic>> _lastValues(Map<String, dynamic> fresh) async {
    const key = 'app_ads_kit_values';
    try {
      final prefs = await SharedPreferences.getInstance();
      if (fresh.isNotEmpty) {
        await prefs.setString(key, jsonEncode(fresh));
      } else if (prefs.getString(key) case final saved?) {
        return jsonDecode(saved) as Map<String, dynamic>;
      }
    } catch (error) {
      log?.call('the last values are not available: $error');
    }
    return fresh;
  }

  /// Consent, tracking permission and SDK start: once, and before any request.
  /// False when the user still has to answer the consent form.
  Future<bool> _started() => _start ??= () async {
        var allowed = true;
        try {
          allowed = await adapter.start(
            consent: manageConsent,
            testGdpr: testGdpr,
            testDevices: testDevices,
          );
          privacyOptionsRequired = await adapter.privacyOptionsRequired();
        } catch (error) {
          log?.call('start: $error');
        }
        return allowed;
      }();

  Future<bool> showPrivacyOptions() async {
    try {
      _start = Future.value(await adapter.showPrivacyOptions());
      reload();
      return true;
    } catch (error) {
      log?.call('privacy options: $error');
      return false;
    }
  }

  /// Premium started or ended, or the consent changed. A premium user keeps no
  /// ad, not even one that is already on the screen. For the others, the ads
  /// that belong on the screen load.
  void reload() {
    if (values == null) return;
    for (final slot in _slots.values.toList()) {
      if (isPremium()) slot.drop();
      slot
        ..failedAt = null
        ..refresh();
      if (slot.views.isNotEmpty) slot.settle();
    }
  }

  // ---- rules ----------------------------------------------------------------

  /// AdMob: `ca-app-pub-123/456`, Ad Manager: `/123/name`.
  static final _unitId = RegExp(r'^(ca-[\w-]+)?/\S+$');

  /// Why [place] has no ad, or null when it may have one.
  String? whyOff(AdPlace place) {
    if (values == null) return 'Ads.init has not run';
    if (isPremium()) return 'premium user';
    final id = '${values![place.key] ?? ''}'.trim();
    if (id.isEmpty) return 'the values have no "${place.key}"';
    if (!_unitId.hasMatch(id)) return '"$id" is not an ad unit id';
    if (!_switch(place.enabledBy)) return '${place.enabledBy} is off';
    return null;
  }

  /// A switch in the values. One that is not there is on.
  bool _switch(String? key) =>
      const {'null', '1', 'true'}.contains('${values?[key]}'.toLowerCase());

  /// `"adRules": {"interOpen": {"every": 3}}` in the values changes a number
  /// without an app update.
  int _rule(AdPlace place, String name, int fallback) {
    final rules = values?['adRules'];
    final own = rules is Map ? rules[place.key] : null;
    return own is Map ? int.tryParse('${own[name]}') ?? fallback : fallback;
  }

  bool _isDue(AdPlace place) {
    final slot = this.slot(place);
    var why = whyOff(place);
    if (why == null && place is FullScreenPlace) {
      final every = _switch(place.everyFlag)
          ? max(1, _rule(place, 'every', place.every))
          : 1;
      final gap = _rule(place, 'minSecondsBetween', place.minSecondsBetween);
      final last = slot.shownAt;
      if (slot.count++ % every != 0) {
        why = 'only call 1 of $every shows an ad';
      } else if (last != null && now().difference(last).inSeconds < gap) {
        why = 'less than $gap s after the last one';
      }
    }
    if (why != null) _log(place, 'skipped, $why');
    return why == null;
  }

  // ---- load -----------------------------------------------------------------

  Future<bool> load(AdPlace place, [Duration? limit]) async {
    final slot = this.slot(place);
    final off = whyOff(place);
    if (off != null) {
      _log(place, 'not loaded, $off');
      return false;
    }
    if (slot.isReady) return true;
    if (!await _online()) return _notNow(slot, 'offline');
    if (!await _started()) {
      return _notNow(slot, 'the user has not answered the consent form');
    }
    // Meanwhile another call may have loaded it, or premium has started.
    if (slot.isReady || isPremium()) return slot.isReady;
    final failed = slot.failedAt;
    if (slot.loading == null &&
        failed != null &&
        (place is NativePlace || place is BannerPlace) &&
        now().difference(failed).inSeconds < 30) {
      _log(place, 'not loaded, it failed a moment ago');
      return false;
    }
    final wait = limit ?? Duration(seconds: place.waitSec);
    return (slot.loading ??= _request(place, slot)).timeout(
      wait,
      onTimeout: () {
        _log(place, 'still loading after ${wait.inSeconds} s');
        return false;
      },
    );
  }

  /// Nothing was requested, so the next [load] may try at once.
  bool _notNow(AdSlot slot, String why) {
    _log(slot.place, 'not loaded, $why');
    slot
      ..failedAt = DateTime(0)
      ..refresh();
    return false;
  }

  Future<bool> _request(AdPlace place, AdSlot slot) async {
    final started = now();
    slot
      ..drop()
      ..failedAt = null;
    try {
      _log(place, 'loading');
      final request = _ask(place);
      final ad = await request.timeout(
        const Duration(minutes: 1),
        onTimeout: () {
          request.then((ad) => ad.dispose()).ignore();
          throw 'no answer for a minute';
        },
      );
      if (isPremium()) {
        ad.dispose();
        return false;
      }
      slot
        ..ad = ad
        ..loadedAt = now();
      final ms = now().difference(started).inMilliseconds;
      _log(place, 'loaded in $ms ms');
      return true;
    } catch (error) {
      slot.failedAt = now();
      _log(place, 'failed to load, $error');
      return false;
    } finally {
      slot
        ..loading = null
        ..refresh();
    }
  }

  Future<bool> _online() async {
    try {
      return await isOnline?.call() ?? true;
    } catch (error) {
      log?.call('isOnline: $error');
      return true;
    }
  }

  /// `async`, so that an error always comes after `slot.loading` was set.
  Future<LoadedAd> _ask(AdPlace place) async {
    final id = '${values?[place.key]}'.trim();
    final (android, ios) = _testUnits[place.type]!;
    final test = defaultTargetPlatform == TargetPlatform.iOS ? ios : android;
    final native = place is NativePlace ? place : null;
    final size = native?.size ?? NativeSize.big;
    final ad = AdLoad(
      type: place.type,
      unitId: testMode ? 'ca-app-pub-3940256099942544/$test' : id,
      onPaid: (value, currency, precision) => _paid(RevenueEvent(
        place: place.key,
        type: place.type,
        unitId: id,
        value: value,
        currency: currency,
        precision: precision,
      )),
      onClick: _quiet,
      size: size,
      factoryId: native?.factoryId ?? '${size.name}NativeAds',
      colors: _colors,
      collapsible: place is BannerPlace && place.collapsible,
    );
    return native != null || place is BannerPlace
        ? adapter.loadView(ad)
        : adapter.loadFullScreen(ad);
  }

  void _paid(RevenueEvent event) {
    log?.call('paid: $event');
    _call('onRevenue', () => onRevenue?.call(event));
  }

  // ---- show -----------------------------------------------------------------

  /// Shows the first of [places] that gets an ad.
  Future<bool> show(
    List<AdPlace> places, {
    VoidCallback? then,
    VoidCallback? onShown,
    VoidCallback? onReward,
    bool wait = false,
    int minSec = 0,
    bool quiet = false,
  }) async {
    if (_asked == places.first) {
      _log(places.first, 'ignored, the call before is still waiting');
      return false; // a second tap must not open the next screen twice
    }
    final started = now();
    var shown = false;
    if (busy) {
      _log(places.first, 'skipped, another full-screen ad is loading or open');
    } else {
      _busy = Completer();
      _asked = places.first;
      var place = await _firstReady(places, quiet);
      if (place != null && _returning && _left) {
        _log(place, 'not shown, the user has left again');
        slot(place).count--; // it waits for the next return
        place = null;
      }
      _returning = false;
      final ad = place == null ? null : slot(place).ad;
      if (ad is FullScreenAd) {
        shown = await _present(place!, ad, wait, onShown, onReward);
      } else {
        _free();
      }
    }
    final rest = Duration(seconds: minSec) - now().difference(started);
    if (!shown && rest > Duration.zero) await Future<void>.delayed(rest);
    if (_asked == places.first) _asked = null;
    then?.call();
    return shown;
  }

  void _free() {
    _busy?.complete();
    _busy = null;
  }

  Future<AdPlace?> _firstReady(List<AdPlace> places, bool quiet) async {
    var loader = false;
    try {
      final due = places.where(_isDue).toList();
      if (due.isEmpty) return null;
      if (!due.any((place) => place.isReady) && !await _online()) {
        _log(due.first, 'skipped, offline');
        for (final place in due) {
          slot(place).count--; // this call does not count
        }
        return null;
      }
      await _started(); // the consent form does not count as waiting time
      final end = now().add(Duration(seconds: due.first.waitSec));
      for (final place in due) {
        if (!loader && !quiet && !place.isReady) {
          loader = true;
          _call('onLoading', () => onLoading?.call(true));
        }
        final left = end.difference(now());
        if (left > Duration.zero && await load(place, left)) return place;
      }
    } catch (error) {
      log?.call('show: $error');
    } finally {
      if (loader) _call('onLoading', () => onLoading?.call(false));
    }
    return null;
  }

  /// Completes when the app should go on. True when the ad was shown.
  Future<bool> _present(
    AdPlace place,
    FullScreenAd ad,
    bool wait,
    VoidCallback? onShown,
    VoidCallback? onReward,
  ) {
    final slot = this.slot(place)..ad = null;
    final goOn = Completer<bool>();
    var open = true;
    late Timer guard;

    void close(bool shown) {
      if (!open) return;
      open = false;
      guard.cancel();
      ad.dispose();
      _free();
      showing.value = false;
      if (!goOn.isCompleted) goOn.complete(shown);
      if (place == _resume && !_loadsLate) load(place); // for the next return
    }

    void onEvent(AdEvent event) {
      _log(place, event.name);
      if (!open) return;
      switch (event) {
        case AdEvent.shown:
          guard.cancel();
          guard = Timer(const Duration(minutes: 5), () => close(true));
          slot.shownAt = now();
          showing.value = true;
          onShown?.call();
        case AdEvent.impression:
          if (wait) return;
          Timer(const Duration(seconds: 1), () {
            if (!goOn.isCompleted) goOn.complete(true);
          });
        case AdEvent.rewarded:
          onReward?.call();
        case AdEvent.closed:
          close(true);
        case AdEvent.failed:
          close(false);
      }
    }

    // The SDK may stay silent. The user must never be stuck, and ads must not
    // stay blocked for the rest of the session.
    guard = Timer(const Duration(seconds: 8), () => close(false));
    try {
      ad.show(onEvent);
    } catch (error) {
      _log(place, 'failed to show, $error');
      close(false);
    }
    return goOn.future;
  }

  // ---- app open ad when the user comes back ---------------------------------

  AppOpenPlace? _resume;
  bool _overAds = false;
  bool _loader = false;

  /// The loader is open for a user who came back.
  bool _returning = false;

  /// Without a loader the ad would jump in front of a user who is busy.
  bool get _loadsLate => _loader && onLoading != null;
  StreamSubscription<bool>? _appState;

  /// The user is out of the app. [_sentAway]: by something the app did.
  bool _left = false;
  bool _sentAway = false;
  int _exits = 0;

  int _holds = 0;
  DateTime? _quietUntil;

  void showOnReturn(AppOpenPlace place, bool overAds, bool loader) {
    _resume = place;
    _overAds = overAds;
    _loader = loader;
    _appState ??= adapter.appState.listen(_onAppState, onError: (_) {});
    if (_loadsLate) return;
    if (loader && values != null) {
      _log(place, 'loaded ahead, Ads.init has no onLoading for the loader');
    }
    load(place);
  }

  void _onAppState(bool front) {
    final place = _resume;
    if (place == null || front != _left) return; // the start, or a repeat
    _left = !front;
    if (!front) {
      _exits++;
      // Decided now: a camera can end before or after the app is back.
      final quiet = _quietUntil;
      _sentAway = busy && !_returning ||
          _holds > 0 ||
          (quiet != null && now().isBefore(quiet));
      if (!busy && !_loadsLate) load(place); // when there is none yet
      return;
    }
    final why = busy || _holds > 0 || _sentAway
        ? 'the user was sent out by the app'
        : skipAppOpen?.call() ?? false
            ? 'skipAppOpen'
            : !_overAds && _slots.values.any(_isInSight)
                ? 'another ad is on the screen'
                : !_loadsLate && !place.isReady
                    ? 'not loaded yet'
                    : null;
    if (_returning) return; // the loader is still open
    if (why == null) {
      _returning = _loadsLate;
      show([place]).whenComplete(() => _returning = false);
    } else {
      _log(place, 'not shown, $why');
      if (!_loadsLate) load(place); // for the next return
    }
  }

  static bool _isInSight(AdSlot slot) => slot.owner?.isInSight ?? false;

  /// A click on an ad leads out of the app in a moment. So does `launchUrl`,
  /// which is done before the browser opens.
  void _quiet() => _quietUntil = now().add(const Duration(seconds: 5));

  Future<T> external<T>(FutureOr<T> Function() action) async {
    final exits = _exits;
    _holds++;
    try {
      final result = await action();
      if (exits == _exits) _quiet();
      return result;
    } finally {
      _holds--;
    }
  }

  // ---- end ------------------------------------------------------------------

  void _cancelPremium() {
    for (final change in _premiumChanges) {
      change.cancel();
    }
  }

  void close() {
    _cancelPremium();
    _appState?.cancel();
  }
}
