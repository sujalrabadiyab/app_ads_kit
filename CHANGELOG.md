## 1.1.0

- `showOnReturn(loader: true)`: the app open ad is requested when the user is
  back, behind the loader of `onLoading`, instead of ahead. No ad is loaded for
  nothing, but the user waits for it.

## 1.0.1

- README: example app, author and license.

## 1.0.0

First public version.

- Each ad of an app is one line: `AppOpenPlace`, `InterstitialPlace`,
  `RewardedPlace`, `NativePlace` and `BannerPlace`.
- The ad unit ids and switches come from one JSON, for example of Firebase
  Remote Config.
- `Ads.init`: GDPR consent, the tracking permission on iOS and the start of the
  SDK, in the order Google asks for.
- Interstitials that go on behind the ad or after it (`wait: true`), and
  `Ads.closed` for a screen that has to wait until no ad is in front of it.
- Native ads and banners with built-in size, background and loading look, and
  Google's template when the app has no layout of its own.
- App open ads when the user comes back, not after the camera or a share sheet
  (`Ads.external`).
- No request and no ad for premium users, from the moment of the purchase.
- Paid events, test ads, and a log that says why an ad did not show.
