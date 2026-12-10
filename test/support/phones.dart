import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A window size and safe area to lay the device out in.
typedef Phone = ({String name, Size size, EdgeInsets padding});

/// A small phone with a home button: 375 x 667 pt, status bar only.
const Phone smallPhone = (
  name: 'small phone 375x667',
  size: Size(375, 667),
  padding: EdgeInsets.only(top: 20),
);

/// An iPhone 17 Pro: 402 x 874 pt, with the Dynamic Island and the home
/// indicator.
const Phone iPhone17Pro = (
  name: 'iPhone 17 Pro 402x874',
  size: Size(402, 874),
  padding: EdgeInsets.only(top: 62, bottom: 34),
);

/// An iPhone 14 Pro Max: 430 x 932 pt, with the Dynamic Island and the
/// home indicator.
const Phone iPhone14ProMax = (
  name: 'iPhone 14 Pro Max 430x932',
  size: Size(430, 932),
  padding: EdgeInsets.only(top: 59, bottom: 34),
);

/// A large phone: 440 x 956 pt.
const Phone largePhone = (
  name: 'large phone 440x956',
  size: Size(440, 956),
  padding: EdgeInsets.only(top: 62, bottom: 34),
);

/// A narrow phone: 320 x 568 pt.
const Phone narrowPhone = (
  name: 'narrow phone 320x568',
  size: Size(320, 568),
  padding: EdgeInsets.only(top: 20),
);

/// A tall Android phone: 412 x 915 dp, with a gesture bar.
const Phone androidPhone = (
  name: 'Android phone 412x915',
  size: Size(412, 915),
  padding: EdgeInsets.only(top: 24, bottom: 24),
);

/// An Android tablet in portrait, where Android 16 may ignore the portrait
/// lock: 800 x 1280 dp.
const Phone androidTablet = (
  name: 'Android tablet 800x1280',
  size: Size(800, 1280),
  padding: EdgeInsets.only(top: 24, bottom: 24),
);

/// An Android tablet in landscape: 1280 x 800 dp.
const Phone androidTabletLandscape = (
  name: 'Android tablet 1280x800',
  size: Size(1280, 800),
  padding: EdgeInsets.only(top: 24, bottom: 24),
);

/// Every size the layout is checked at.
const List<Phone> allSizes = <Phone>[
  narrowPhone,
  smallPhone,
  iPhone17Pro,
  largePhone,
  androidPhone,
  androidTablet,
  androidTabletLandscape,
];

/// Sets the test window to [phone] at [devicePixelRatio], until the test
/// ends.
void usePhone(WidgetTester tester, Phone phone, {double devicePixelRatio = 3}) {
  tester.view.devicePixelRatio = devicePixelRatio;
  tester.view.physicalSize = phone.size * devicePixelRatio;
  tester.view.padding = FakeViewPadding(
    left: phone.padding.left * devicePixelRatio,
    top: phone.padding.top * devicePixelRatio,
    right: phone.padding.right * devicePixelRatio,
    bottom: phone.padding.bottom * devicePixelRatio,
  );
  addTearDown(tester.view.reset);
}
