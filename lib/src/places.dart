import 'package:flutter/widgets.dart';

import 'ad_view.dart';
import 'adapter.dart';
import 'engine.dart';

/// One ad of the app. Declare every ad once, and use it by its name:
///
/// ```dart
/// abstract final class MyAds {
///   static const home = NativePlace('nativeHome', size: NativeSize.small);
///   static const open = InterstitialPlace('interOpen', every: 2);
/// }
///
/// MyAds.home.widget()
/// MyAds.open.show(then: openScreen);
/// ```
///
/// A new ad is a new line, and an ad whose line is deleted is gone.
///
/// [key] is the name of its ad unit id in the values given to `Ads.init`. The
/// place is off when there is no such value, or when the value is not an ad
/// unit id: an empty text, `off`, `0`, `11`.
sealed class AdPlace {
  const AdPlace(this.key, {this.enabledBy, this.waitSec = 10});

  final String key;

  /// The name of a switch in the same values. `"0"` or `false` turns the place
  /// off, `"1"`, `true` or a missing switch leaves it on.
  final String? enabledBy;

  /// How long [load] and `show` wait for the ad. An ad that comes later is
  /// kept for the next time.
  final int waitSec;

  AdType get type;

  /// The place has an ad unit id, its switch is on and the user is not premium.
  bool get isOn => engine.whyOff(this) == null;

  /// An ad is loaded and can be shown now.
  bool get isReady => isOn && engine.slot(this).isReady;

  /// Loads the ad ahead of time. Safe to call at any time: it never makes a
  /// second request while one is running or an ad is waiting, and none at all
  /// when the place is off or the user is premium. True when the ad is ready.
  Future<bool> load() => engine.load(this);

  /// Its name in the log.
  @override
  String toString() => key;
}

/// An interstitial or an app open ad.
sealed class FullScreenPlace extends AdPlace {
  const FullScreenPlace(
    super.key, {
    super.enabledBy,
    super.waitSec,
    this.every = 1,
    this.everyFlag,
    this.minSecondsBetween = 0,
  }) : assert(every > 0);

  /// 2: every second call shows an ad, starting with the first.
  final int every;

  /// The name of a switch in the values. When it is off, every call shows an
  /// ad, whatever [every] says.
  final String? everyFlag;

  /// Seconds that have to pass before this place shows an ad again.
  final int minSecondsBetween;

  /// Loads the ad if needed and shows it. [then] always runs, once, when the
  /// app should go on:
  ///
  /// * a second after the ad has appeared, so the next screen opens behind it,
  /// * with [wait], only after the ad was closed,
  /// * at once when there is no ad.
  ///
  /// The future completes at the same moment, true when an ad was shown. A
  /// second tap on the button before that does nothing.
  Future<bool> show({
    VoidCallback? then,
    bool wait = false,
    VoidCallback? onShown,
  }) =>
      engine.show([this], then: then, wait: wait, onShown: onShown);

  /// The next call shows an ad, whatever [every] says.
  void resetCount() => engine.slot(this).count = 0;

  /// The next call counts as already made. With `every: 2`, it shows no ad.
  void skipNext() => engine.slot(this).count++;
}

class InterstitialPlace extends FullScreenPlace {
  const InterstitialPlace(
    super.key, {
    super.enabledBy,
    super.waitSec,
    super.every,
    super.everyFlag,
    super.minSecondsBetween,
  });

  @override
  AdType get type => AdType.interstitial;
}

class AppOpenPlace extends FullScreenPlace {
  const AppOpenPlace(
    super.key, {
    super.enabledBy,
    super.waitSec,
    super.every,
    super.everyFlag,
    super.minSecondsBetween,
  });

  @override
  AdType get type => AdType.appOpen;

  /// From now on this ad shows each time the user comes back to the app. Call
  /// it on the home screen, so the screens before it never get one. Safe to
  /// call again.
  ///
  /// Google does not want an app open ad on top of another ad. So none shows
  /// while a native ad or a banner is on the screen, unless [overAds] is true.
  ///
  /// The ad is loaded ahead and appears at once. With [loader] it is only
  /// requested when the user is back: no ad is loaded for nothing, but the user
  /// waits behind the loader of `onLoading`, [waitSec] at most.
  void showOnReturn({bool overAds = false, bool loader = false}) =>
      engine.showOnReturn(this, overAds, loader);
}

/// A rewarded ad, or a rewarded interstitial with `interstitial: true`. Both
/// need a screen that says what the user gets and lets them refuse.
class RewardedPlace extends AdPlace {
  const RewardedPlace(
    super.key, {
    super.enabledBy,
    super.waitSec,
    this.interstitial = false,
  });

  final bool interstitial;

  @override
  AdType get type =>
      interstitial ? AdType.rewardedInterstitial : AdType.rewarded;

  /// Shows the ad and waits until it is closed.
  ///
  /// * true: the user may have it. The reward was earned, or there is nothing
  ///   to watch (premium user, or the place is off).
  /// * false: the user closed the ad too early, or tapped the button again
  ///   while the ad was loading or open.
  /// * null: no ad could be loaded. `await place.show() ?? true` lets the user
  ///   have it then.
  Future<bool?> show() async {
    if (engine.values != null && !isOn) return true;
    if (engine.busy) return false;
    var earned = false;
    final shown = await engine.show(
      [this],
      wait: true,
      onReward: () => earned = true,
    );
    return shown ? earned : null;
  }
}

class NativePlace extends AdPlace {
  const NativePlace(
    super.key, {
    super.enabledBy,
    super.waitSec,
    this.size = NativeSize.big,
    this.factoryId,
    this.row = 0,
  });

  final NativeSize size;

  /// The layout registered in `MainActivity` and `AppDelegate`. Default:
  /// `smallNativeAds`, `bigNativeAds` or `fullNativeAds`, by [size]. Without
  /// such a layout, Google's own template is used.
  final String? factoryId;

  /// Tells the ads of one list apart, see [at].
  final int row;

  @override
  AdType get type => AdType.native;

  /// The same place for one row of a list. An ad can be in one widget only, so
  /// each row gets an ad of its own: `MyAds.list.at(row).widget()`. The newest
  /// five stay loaded while the user scrolls.
  NativePlace at(int row) => NativePlace(
        key,
        enabledBy: enabledBy,
        waitSec: waitSec,
        size: size,
        factoryId: factoryId,
        row: row,
      );

  @override
  String toString() => row == 0 ? key : '$key $row';

  /// The ad, with its background, its loading look and its size. It loads by
  /// itself if it was not loaded before, and takes no room at all ([margin]
  /// included) when the place is off, the ad failed or the user is premium.
  Widget widget({
    double? height,
    EdgeInsetsGeometry? margin,
    double radius = 0,
    Color? background,
    Widget? loading,
  }) =>
      AdView(
        this,
        height: height,
        margin: margin,
        radius: radius,
        background: background,
        loading: loading,
      );
}

class BannerPlace extends AdPlace {
  const BannerPlace(
    super.key, {
    super.enabledBy,
    super.waitSec,
    this.collapsible = false,
  });

  /// Opens large and folds down to a normal banner.
  final bool collapsible;

  @override
  AdType get type => AdType.banner;

  /// The banner, as wide as the screen. It keeps its room while it loads and
  /// takes none when the place is off, the ad failed or the user is premium.
  Widget widget({EdgeInsetsGeometry? margin}) => AdView(this, margin: margin);
}
