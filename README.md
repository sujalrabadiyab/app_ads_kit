# app_ads_kit

AdMob ads with very little code: each ad of your app is one line, and one line
shows it. The ad unit ids come from one JSON, for example in Firebase Remote
Config, so you can change or switch off every ad without an update.

```dart
abstract final class MyAds {
  static const splash = AppOpenPlace('splash');
  static const home = NativePlace('home', size: NativeSize.small);
  static const openPage = InterstitialPlace('openPage', every: 2);
}

await Ads.init(values: json, isPremium: () => premium.value);

Ads.showSplash([MyAds.splash], then: goHome);  // splash screen
MyAds.home.widget()                            // a native ad
MyAds.openPage.show(then: openPage);           // an ad on every second tap
```

Every call is safe at any time. When an ad is off, the user is premium or
offline, or something fails, no ad shows and the app goes on. `then` always
runs, exactly once, also when the user taps twice.

What you do not have to write:

- **Consent:** the GDPR form, or else the tracking permission on iOS, then the
  SDK, and only then the first request.
- **Requests:** one per ad. A second `load()` joins the first one, and an ad
  that comes too late is kept for the next time.
- **Premium:** no request at all, and ads leave the screen at the moment of the
  purchase.
- **Old ads:** replaced after 1 hour, app open ads after 4 hours.
- **App open ads:** none after another ad or a click on one, and none after the
  camera or a share sheet when you wrap it in `Ads.external`.
- **Native ads:** size, background, margin, round corners and a loading look.
  Without an ad they take no room.
- **Test ads:** in every build that is not a release.
- **The reason:** the log says why an ad did not show.

## Set up

1. Add the package:

   ```
   flutter pub add app_ads_kit
   ```

2. Put your AdMob app id in `AndroidManifest.xml` and `Info.plist`
   ([Google's guide](https://developers.google.com/admob/flutter/quick-start)),
   and `NSUserTrackingUsageDescription` in `Info.plist`.

3. List your ads. The text is the name of the ad unit id in your JSON:

   ```dart
   abstract final class MyAds {
     static const splash = AppOpenPlace('splash');
     static const splashInter = InterstitialPlace('splashInter');
     static const home = NativePlace('home', size: NativeSize.small);
     static const list = NativePlace('list', enabledBy: 'showListAds');
     static const openPage = InterstitialPlace('openPage', every: 2);
     static const coins = RewardedPlace('coins');
     static const guide = BannerPlace('guide');
     static const comeBack = AppOpenPlace('comeBack');
   }
   ```

   A new ad is a new line. An ad you no longer need: delete its line, and the
   compiler shows where it was used.

4. Call `Ads.init` once on the splash screen, after Remote Config. Only the first
   two arguments are required:

   ```dart
   final text = FirebaseRemoteConfig.instance.getString('ads');
   await Ads.init(
     values: text.isEmpty ? {} : jsonDecode(text),
     isPremium: () => premium.value,

     premiumChanges: [premium.stream], // or call Ads.premiumChanged()
     isOnline: hasInternet,
     skipAppOpen: () => paywallIsOpen,
     onRevenue: sendToAnalytics,
     onLoading: (show) => show ? openLoader() : closeLoader(),
   );
   ```

## Show ads

| Ad | Code |
|---|---|
| Splash screen, the first of the list that has an ad | `Ads.showSplash([MyAds.splash, MyAds.splashInter], then: goHome)` |
| Interstitial | `MyAds.openPage.show(then: openPage)` |
| The user comes back to the app | `MyAds.comeBack.showOnReturn()`, once on Home |
| Native ad, banner | `MyAds.home.widget()`, `MyAds.guide.widget()` |
| Native ads in a list, one per row | `MyAds.list.at(row).widget()` |
| Rewarded ad | `if (await MyAds.coins.show() ?? true) addCoins();` |

With several ads in one call, the next one is only requested when the one before
is off or has none. `Ads.showFirst([...], then: ...)` does the same on any other
screen. Without an ad, `showSplash` goes on after 3 seconds (`minSec`).

In a list, the newest five ads stay loaded while the user scrolls, and a list
that flies by asks for none.

### Go on now, or after the ad?

| The app should go on | Code |
|---|---|
| Behind the ad, a second after it has appeared | `MyAds.openPage.show(then: openPage)` |
| When the ad was closed | `MyAds.openPage.show(then: openPage, wait: true)` |
| On the next screen, when no ad is in front of it any more | `await Ads.closed` |

The first one looks fastest: the next screen is ready when the user closes the
ad. But a screen that asks for a permission or starts a video as soon as it
opens would do so behind the ad. Let it wait:

```dart
@override
void initState() {
  super.initState();
  _start();
}

Future<void> _start() async {
  await Ads.closed; // comes back at once when there is no ad
  if (!mounted) return;
  await Permission.camera.request();
}
```

### Ahead of time

```dart
MyAds.home.load();             // for the next screen
MyAds.home.isOn                // it has an id, its switch is on, not premium
MyAds.home.isReady             // loaded, can be shown now

MyAds.openPage.resetCount();   // `every`: the next call shows an ad
MyAds.openPage.skipNext();     // `every`: the next call counts as made
```

A native ad as a page of a `PageView`:

```dart
// The screen before. Waits `waitSec` at most.
await MyAds.intro.load();

// The State of the PageView. Decided once, or the pages would move when the ad
// comes.
final bool _withAd = MyAds.intro.isReady;

PageView(children: [
  const FirstPage(),
  if (_withAd) MyAds.intro.widget(),
  const LastPage(),
])
```

### Screens outside the app

Camera, gallery, share sheet, app settings, store page and `launchUrl` send the
user out of the app. Wrap them, so that no app open ad shows on the way back:

```dart
final image = await Ads.external(() => picker.pickImage(source: source));
```

### Rewarded ads

`show()` waits until the ad is closed and tells you what happened:

- `true`: watched to the end, or nothing to watch (premium user, ad switched off).
- `false`: closed too early.
- `null`: no ad could be loaded. `?? true` gives the reward anyway, `?? false`
  does not.

An ad for coins or credits needs its button only while there is something to
watch, or a premium user would get the coins without an ad:

```dart
if (MyAds.coins.isOn)
  TextButton(onPressed: _earn, child: const Text('Watch an ad: +5 coins')),

Future<void> _earn() async {
  final watched = await MyAds.coins.show();
  if (watched == null) showMessage('No ad is ready right now.');
  if (watched == true) addCoins(5);
}
```

### Banners

At the bottom of a screen, above the buttons of the phone:

```dart
Scaffold(bottomNavigationBar: SafeArea(child: MyAds.guide.widget()))
```

### The privacy row in Settings

```dart
if (Ads.privacyOptionsRequired)
  ListTile(title: const Text('Privacy options'), onTap: Ads.showPrivacyOptions)
```

## Options

| Option | For | Default |
|---|---|---|
| `enabledBy: 'showListAds'` | all | no switch. A switch in the JSON: `"0"` or `false` = off, missing = on |
| `waitSec` | all | 10. How long `show` and `load` wait for the ad |
| `every` | interstitial, app open | 1. `2`: every second call, starting with the first |
| `everyFlag` | interstitial, app open | none. A switch in the JSON. Off: every call shows an ad |
| `minSecondsBetween` | interstitial, app open | 0 |
| `size` | native | `NativeSize.big`, or `small`, `full` |
| `factoryId` | native | `smallNativeAds`, `bigNativeAds`, `fullNativeAds` |
| `collapsible` | banner | false |
| `interstitial` | rewarded | false. True for a rewarded interstitial |

`widget()` of a native ad takes `height`, `margin`, `radius`, `background` and
`loading`.

## The JSON

```json
{
  "splash": "ca-app-pub-1234567890/1111111111",
  "home": "ca-app-pub-1234567890/2222222222",
  "openPage": "off",
  "showListAds": "1"
}
```

- An ad is off when its id is missing or is not an ad unit id: `""`, `"0"`,
  `"off"`.
- All other keys are ignored. Read your own from `Ads.values`.
- Android and iOS need different ids: use a condition in Remote Config.
- No Firebase? Any Map works.
- The last JSON is saved on the phone (`shared_preferences`) and used on a launch
  where you give an empty one.

Optional keys:

| Key | What it does |
|---|---|
| `adRules` | `{"openPage": {"every": 3, "minSecondsBetween": 60}}` changes these numbers without an app update |
| `nativeBGColor`, `headerTextColor`, `bodyTextColor`, `btnBgColor`, `btnTextColor` | `#RRGGBB`. The look of native ads: background, loading look and Google's template |

## Native layouts

Register your own layouts as `smallNativeAds`, `bigNativeAds` and `fullNativeAds`
([Google's guide](https://developers.google.com/admob/flutter/native/platforms)),
or give a place another `factoryId`. A size without a layout uses Google's
template.

## Revenue

`onRevenue` gets every paid event:

```dart
void sendToAnalytics(RevenueEvent e) => FirebaseAnalytics.instance
    .logEvent(name: e.event, parameters: e.params);
```

An AdMob app that is linked to Firebase already reports `ad_impression` by
itself. Do not send it again, or your revenue counts twice.

## Test

- **No ad? Read the log.** It says why, for each ad:
  `[ads] list: not loaded, showListAds is off`.
- `testMode` is on in every build that is not a release. Set it to `true` or
  `false` to decide yourself.
- `testGdpr: true` with `testDevices: ['...']` shows the consent form as in
  Europe. The log of the first run prints the id of the device.
- In widget tests, `Ads.useAdapter(...)` replaces Google by a fake network. See
  `test/fake_network.dart` in this package.

## Google's rules

- An app open ad should not cover another ad. So `showOnReturn()` shows none
  while a native ad or a banner is on the screen. `showOnReturn(overAds: true)`
  shows it on every return.
- The app open ad for a return is loaded ahead, so it appears at once, but the
  last one of a session stays unused. `showOnReturn(loader: true)` requests it
  only when the user is back. They then wait behind your `onLoading` loader,
  `waitSec` at most, so the loader has to cover the screen. Without `onLoading`
  the ad is loaded ahead as usual.
- App open ads are for opening the app and for coming back to it. Between two
  screens of the app, for example after the intro, use an interstitial.
- Before a rewarded ad, say what the user gets and let them refuse.
- Create the consent message in the AdMob console, under Privacy & messaging.
  When there is none, or Google does not answer in time, ads are still
  requested. An app that asks for consent itself passes `manageConsent: false`.
- A limit per user is set in the AdMob console, under frequency capping of the
  ad unit.
- An app for children: call `MobileAds.instance.updateRequestConfiguration` with
  the child settings before `Ads.init`.

---

## Example App

Check out the [example app](example/main.dart) for a complete working showcase of all ad types.

---

## Authors & Contributors

* **Sujal Rabadiya** (Author)

---

## License

This package is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.
