import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/consts/eh_consts.dart';
import 'package:jhentai/src/model/image_limit.dart';
import 'package:jhentai/src/utils/image_limit_parser.dart';

void main() {
  test('parses donor-style account quota and Reset Quota action', () {
    ImageLimit limit = ImageLimitParser.parse('''
<div class="stuffbox">
  <div class="homebox">
    <p>You are currently at <strong>1,234</strong> towards a limit of <strong>20,000</strong>.</p>
    <p>This restriction is based on your account, and is independent of the restriction based on your IP.</p>
    <p>Resetting the restriction will cost <strong>5,000</strong> GP.</p>
    <form action="" method="post">
      <p><input type="submit" name="reset_imagelimit" value="Reset Quota"></p>
    </form>
  </div>
</div>
''');

    expect(limit.kind, ImageLimitKind.account);
    expect(limit.currentConsumption, 1234);
    expect(limit.totalLimit, 20000);
    expect(limit.resetCost, 5000);
    expect(limit.actionValue, ImageLimit.resetQuotaValue);
    expect(limit.restrictionMessage, isNull);
    expect(limit.canSubmitAction, isTrue);
    expect(limit.isResetAction, isTrue);
  });

  test('parses account quota when reset paragraph also repeats current usage', () {
    ImageLimit limit = ImageLimitParser.parse('''
<div class="stuffbox">
  <div class="homebox">
    <p>You are currently at <strong>800</strong> towards a limit of <strong>5,000</strong>.</p>
    <p>This restriction is based on your account, and is independent of the restriction based on your IP.</p>
    <p>Resetting the restriction from <strong>800</strong> to <strong>0</strong> will cost <strong>1,250</strong> GP.</p>
    <form method="post">
      <p><input type="submit" name="reset_imagelimit" value="Reset Quota"></p>
    </form>
  </div>
</div>
''');

    expect(limit.kind, ImageLimitKind.account);
    expect(limit.currentConsumption, 800);
    expect(limit.totalLimit, 5000);
    expect(limit.resetCost, 1250);
    expect(limit.actionValue, ImageLimit.resetQuotaValue);
  });

  test('parses Unlock Quota and IP restriction message without hiding status', () {
    ImageLimit limit = ImageLimitParser.parse('''
<div class="stuffbox">
  <div class="homebox">
    <p>Due to a high request rate, your IP is currently restricted to lower-resolution images.</p>
    <p>This restriction is based on your IP, and is independent of the restriction based on your account.</p>
    <p>Unlocking a high-resolution quota will cost <strong>20,000</strong> GP.</p>
    <form action="" method="post">
      <p><input type="submit" name="reset_imagelimit" value="Unlock Quota"></p>
    </form>
  </div>
</div>
''');

    expect(limit.kind, ImageLimitKind.ipRestricted);
    expect(limit.currentConsumption, isNull);
    expect(limit.totalLimit, isNull);
    expect(limit.resetCost, 20000);
    expect(limit.actionValue, ImageLimit.unlockQuotaValue);
    expect(limit.isUnlockAction, isTrue);
    expect(limit.restrictionMessage, contains('currently restricted to lower-resolution images'));
  });

  test('parses IP quota with Unlock Quota when the IP is not currently restricted', () {
    ImageLimit limit = ImageLimitParser.parse('''
<div class="stuffbox">
  <div class="homebox">
    <p>This restriction is based on your IP, and is independent of the restriction based on your account.</p>
    <p>Unlocking a high-resolution quota will cost <strong>20,000</strong> GP.</p>
    <form method="post">
      <p><input type="submit" name="reset_imagelimit" value="Unlock Quota"></p>
    </form>
  </div>
</div>
''');

    expect(limit.kind, ImageLimitKind.ip);
    expect(limit.resetCost, 20000);
    expect(limit.actionValue, ImageLimit.unlockQuotaValue);
    expect(limit.restrictionMessage, isNull);
    expect(limit.canSubmitAction, isTrue);
  });

  test('does not treat Unlock Quota as a hidden non-donor state', () {
    ImageLimit limit = ImageLimitParser.parse('''
<div class="homebox">
  <p>This restriction is based on your IP.</p>
  <form><input type="submit" name="reset_imagelimit" value="Unlock Quota"></form>
</div>
''');

    expect(limit.kind, isNot(ImageLimitKind.unknown));
    expect(limit.actionValue, ImageLimit.unlockQuotaValue);
  });

  test('form body uses reset_imagelimit and the page action value', () {
    expect(
      ImageLimit.formBody(ImageLimit.resetQuotaValue),
      {'reset_imagelimit': 'Reset Quota'},
    );
    expect(
      ImageLimit.formBody(ImageLimit.unlockQuotaValue),
      {'reset_imagelimit': 'Unlock Quota'},
    );
  });

  test('keeps iq cookie name and value from a home.php Set-Cookie header', () {
    Cookie cookie = Cookie.fromSetCookieValue(
      'iq=quota-token-24h; expires=Thu, 24 Dec 2026 03:00:00 GMT; path=/; domain=.e-hentai.org',
    );
    expect(cookie.name, EHConsts.iqCookieName);
    expect(cookie.value, 'quota-token-24h');
  });
}
