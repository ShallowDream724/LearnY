import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/urls.dart' as urls;
import 'sso_fallback_page_parser.dart';

enum SsoNavigationKind { allow, block, consumeTicket }

class SsoNavigationInstruction {
  const SsoNavigationInstruction._({required this.kind, this.roamingCallback});

  const SsoNavigationInstruction.allow()
    : this._(kind: SsoNavigationKind.allow);

  const SsoNavigationInstruction.block()
    : this._(kind: SsoNavigationKind.block);

  const SsoNavigationInstruction.consumeTicket(Uri callback)
    : this._(kind: SsoNavigationKind.consumeTicket, roamingCallback: callback);

  final SsoNavigationKind kind;
  final Uri? roamingCallback;

  bool get shouldConsumeTicket => kind == SsoNavigationKind.consumeTicket;
  bool get shouldBlockNavigation => kind != SsoNavigationKind.allow;
}

class SsoTicketParser {
  const SsoTicketParser();

  SsoNavigationInstruction inspectNavigation(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null && urls.isLearnRoamingCallback(uri)) {
      return SsoNavigationInstruction.consumeTicket(uri);
    }

    return const SsoNavigationInstruction.allow();
  }

  bool shouldAttemptFallback(String url) =>
      isLearnFallbackPageUri(Uri.tryParse(url));
}

/// Tracks the tickets handed off to Dio for one WebView login.
class SsoRoamingNavigation {
  SsoRoamingNavigation(this._parser);

  final SsoTicketParser _parser;
  final _consumedTickets = <String>{};

  SsoNavigationInstruction inspectNavigation(
    String url, {
    required bool canPreventNavigation,
    required bool canConsumeTicket,
  }) {
    if (!canPreventNavigation) return const SsoNavigationInstruction.allow();
    final instruction = _parser.inspectNavigation(url);
    final callback = instruction.roamingCallback;
    if (callback == null) return instruction;
    if (!canConsumeTicket ||
        !_consumedTickets.add(callback.queryParameters['ticket']!)) {
      return const SsoNavigationInstruction.block();
    }
    return instruction;
  }
}

final ssoTicketParserProvider = Provider<SsoTicketParser>((ref) {
  return const SsoTicketParser();
});
