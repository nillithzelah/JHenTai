import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../model/image_limit.dart';

class ImageLimitParser {
  static ImageLimit parse(String html) {
    Document document = html_parser.parse(html);
    Element? homebox = document.querySelector('.stuffbox > .homebox') ?? document.querySelector('.homebox');
    if (homebox == null) {
      return const ImageLimit(kind: ImageLimitKind.unknown);
    }

    String? actionValue = homebox.querySelector('input[name="${ImageLimit.formFieldName}"]')?.attributes['value']?.trim();
    if (actionValue != null && actionValue.isEmpty) {
      actionValue = null;
    }

    List<int> counts = homebox
        .querySelectorAll('p > strong')
        .map((e) => int.tryParse(e.text.replaceAll(',', '').trim()))
        .whereType<int>()
        .toList();

    int? currentConsumption;
    int? totalLimit;
    int? resetCost;
    if (counts.length >= 3) {
      currentConsumption = counts.first;
      totalLimit = counts[1];
      resetCost = counts.last;
    } else if (counts.length == 2) {
      currentConsumption = counts[0];
      totalLimit = counts[1];
    } else if (counts.length == 1) {
      resetCost = counts[0];
    }

    String homeboxText = homebox.text;
    String? restrictionMessage;
    for (Element paragraph in homebox.querySelectorAll('p')) {
      String text = paragraph.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.toLowerCase().contains(ImageLimit.ipRestrictedSnippet)) {
        restrictionMessage = text;
        break;
      }
    }

    bool hasAccountNumbers = currentConsumption != null && totalLimit != null;
    bool basedOnIp = homeboxText.contains('based on your IP');
    ImageLimitKind kind;
    if (hasAccountNumbers) {
      kind = ImageLimitKind.account;
    } else if (restrictionMessage != null) {
      kind = ImageLimitKind.ipRestricted;
    } else if (actionValue == ImageLimit.unlockQuotaValue || basedOnIp) {
      kind = ImageLimitKind.ip;
    } else {
      kind = ImageLimitKind.unknown;
    }

    return ImageLimit(
      kind: kind,
      currentConsumption: currentConsumption,
      totalLimit: totalLimit,
      resetCost: resetCost,
      actionValue: actionValue,
      restrictionMessage: restrictionMessage,
    );
  }
}
