import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'incoming_share_handler.dart';

/// Snackbars pour les partages reçus sur le flux (abonnement fait au bootstrap).
class IncomingShareListener extends ConsumerStatefulWidget {
  const IncomingShareListener({
    super.key,
    required this.router,
    required this.child,
  });

  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<IncomingShareListener> createState() =>
      _IncomingShareListenerState();
}

class _IncomingShareListenerState extends ConsumerState<IncomingShareListener> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      bindShareMediaStream(ref: ref, router: widget.router);
      registerShareUserMessage(_snack);
    });
  }

  @override
  void dispose() {
    registerShareUserMessage(null);
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}