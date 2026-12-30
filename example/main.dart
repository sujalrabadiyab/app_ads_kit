import 'package:app_ads_kit/app_ads_kit.dart';
// Its replacement needs a newer Flutter than this package.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Every ad of the app is one line. The text is the name of its id in [json].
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

/// In a real app this is one Firebase Remote Config parameter. These are
/// Google's test ads for Android.
const json = <String, dynamic>{
  'splash': 'ca-app-pub-3940256099942544/9257395921',
  'splashInter': 'ca-app-pub-3940256099942544/1033173712',
  'home': 'ca-app-pub-3940256099942544/2247696110',
  'list': 'ca-app-pub-3940256099942544/2247696110',
  'openPage': 'ca-app-pub-3940256099942544/1033173712',
  'coins': 'ca-app-pub-3940256099942544/5224354917',
  'guide': 'ca-app-pub-3940256099942544/9214589741',
  'comeBack': 'ca-app-pub-3940256099942544/9257395921',
  'showListAds': '1',
};

final premium = ValueNotifier(false);

void main() {
  premium.addListener(Ads.premiumChanged);
  runApp(const MaterialApp(home: SplashPage()));
}

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    await Ads.init(values: json, isPremium: () => premium.value);
    MyAds.home.load(); // while the splash ad is on the screen
    await Ads.showSplash([MyAds.splash, MyAds.splashInter], then: _openHome);
  }

  void _openHome() => Navigator.pushReplacement(
        context,
        MaterialPageRoute<void>(builder: (_) => const HomePage()),
      );

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: FlutterLogo(size: 96)));
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _coins = 0;

  @override
  void initState() {
    super.initState();
    MyAds.comeBack.showOnReturn();
  }

  void _open(Widget page) => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => page),
      );

  Future<void> _earn() async {
    final earned = await MyAds.coins.show() ?? false;
    if (earned && mounted) setState(() => _coins += 10);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('$_coins coins')),
        body: ListView(
          children: [
            ListTile(
              title: const Text('Open a page, with an ad every second time'),
              onTap: () => MyAds.openPage.show(
                then: () => _open(const DetailPage()),
              ),
            ),
            // Nothing to watch for a premium user, so no button.
            ValueListenableBuilder(
              valueListenable: premium,
              builder: (_, __, ___) => MyAds.coins.isOn
                  ? ListTile(
                      title: const Text('Watch an ad for 10 coins'),
                      onTap: _earn,
                    )
                  : const SizedBox(),
            ),
            ListTile(
              title: const Text('A list with ads'),
              onTap: () => _open(const ListPage()),
            ),
            ValueListenableBuilder(
              valueListenable: premium,
              builder: (_, value, __) => SwitchListTile(
                title: const Text('Premium: no ads'),
                value: value,
                onChanged: (value) => premium.value = value,
              ),
            ),
            if (Ads.privacyOptionsRequired)
              const ListTile(
                title: Text('Privacy options'),
                onTap: Ads.showPrivacyOptions,
              ),
          ],
        ),
        bottomNavigationBar: SafeArea(child: MyAds.home.widget()),
      );
}

/// It opens behind the ad, and starts when the ad is gone.
class DetailPage extends StatefulWidget {
  const DetailPage({super.key});

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    await Ads.closed;
    // The place to ask for a permission, or to start a video.
    if (mounted) setState(() => _started = true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(_started ? 'Started' : 'Waiting for the ad')),
        bottomNavigationBar: SafeArea(child: MyAds.guide.widget()),
      );
}

/// An ad after every fifth row, each with its own `at(number)`.
class ListPage extends StatelessWidget {
  const ListPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: ListView.builder(
          itemCount: 30,
          itemBuilder: (_, i) => i % 6 == 5
              ? MyAds.list.at(i ~/ 6).widget(margin: const EdgeInsets.all(12))
              : ListTile(title: Text('Row ${i - i ~/ 6 + 1}')),
        ),
      );
}
