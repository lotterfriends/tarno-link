import 'dart:async';

import 'tab_channel.dart';

/// Nativ gibt es nur einen Prozess: Er synchronisiert immer selbst.
FutureOr<void Function()> acquireSyncLeadership(String name) => _noop;

/// Nativ ändert kein anderer Tab die Daten.
Stream<void> otherTabChanges() => const Stream.empty();

/// Nativ gibt es keine anderen Tabs.
TabChannel? openTabChannel(String name) => null;

void _noop() {}
