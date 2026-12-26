import 'package:flutter/widgets.dart';
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/koyze_icon.dart';

/// Matches any rendered icon ([SFIcon] from [KoyzeIcon] or raw [Icon] from
/// Flutter's built-in Cupertino widgets) matching [icon] or its SF Symbols
/// mapping. Matches only leaf icon widgets so counts stay 1:1 with icons.
Finder findKoyzeIcon(IconData icon) {
  final resolved = resolveSfIcon(icon);
  return find.byWidgetPredicate(
    (widget) =>
        (widget is SFIcon &&
            (widget.icon == resolved || widget.icon == icon)) ||
        (widget is Icon && widget.icon == icon),
    description: 'icon $icon',
  );
}
