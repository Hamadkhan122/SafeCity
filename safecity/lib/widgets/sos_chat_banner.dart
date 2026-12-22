import '../services/evaluation_firebase.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../screens/sos_chat_screen.dart';
import '../services/sos_chat_service.dart';

/// Retains a stable stream and avoids exposing emergency message text on Home.
class SosChatBanner extends StatefulWidget {
  final String uid;
  const SosChatBanner({super.key, required this.uid});

  @override
  State<SosChatBanner> createState() => _SosChatBannerState();
}

class _SosChatBannerState extends State<SosChatBanner> {
  late Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _stream;

  @override
  void initState() {
    super.initState();
    _stream = SosChatService.myActiveChats(widget.uid);
  }

  @override
  void didUpdateWidget(covariant SosChatBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid) {
      _stream = SosChatService.myActiveChats(widget.uid);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != widget.uid) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError || snap.connectionState == ConnectionState.waiting) {
          return const SizedBox.shrink();
        }
        final chats = snap.data ?? [];
        return Column(
          children: [
            for (final c in chats)
              if (c.data()['participants'] is List &&
                  (c.data()['participants'] as List).contains(widget.uid))
                _card(
                  context,
                  c.id,
                  c.data(),
                  cached: c.metadata.isFromCache || c.metadata.hasPendingWrites,
                ),
          ],
        );
      },
    );
  }

  Widget _card(
    BuildContext context,
    String chatId,
    Map<String, dynamic> c, {
    required bool cached,
  }) {
    final mine = c['ownerId'] == widget.uid;
    final title = mine
        ? 'Your emergency SOS'
        : '${c['ownerName'] ?? 'Someone'} needs help';
    final subtitle = cached
        ? 'Last known active · status unconfirmed'
        : 'Tap to open emergency chat';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: const Color(0xFF991B1B),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => SosChatScreen(chatId: chatId)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.sos, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cached ? 'CACHED SOS' : 'ACTIVE SOS',
                        style: const TextStyle(
                          color: Color(0xFFFECACA),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: .8,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: Color(0xFFFEE2E2),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right, color: Colors.white),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
