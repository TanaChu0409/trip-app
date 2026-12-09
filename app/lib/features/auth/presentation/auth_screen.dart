import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:trip_planner_app/core/diagnostics/diagnostic_screen.dart';
import 'package:trip_planner_app/core/router/invite_link_controller.dart';
import 'package:trip_planner_app/core/supabase/supabase_error_formatter.dart';
import 'package:trip_planner_app/features/auth/data/auth_service.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  bool _busy = false;
  String? _errorMessage;

  Future<void> _signIn(InviteLinkController invites) async {
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    try {
      await invites.prepareForSignIn();
      if (!mounted) return;
      final launched = await ref.read(authServiceProvider).signInWithGoogle();
      if (!launched && mounted) {
        setState(() => _errorMessage = '無法開啟 Google 登入，請再試一次。');
      }
    } catch (error) {
      if (mounted) {
        final message = error is PendingInviteStorageException
            ? '無法保留邀請。請確認瀏覽器允許儲存資料，或登入後重新開啟邀請連結。'
            : SupabaseErrorFormatter.userMessage(error);
        setState(() => _errorMessage = message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leaveInvite(InviteLinkController invites) async {
    setState(() => _errorMessage = null);
    if (!await invites.clear() && mounted) {
      setState(() => _errorMessage = '無法從裝置移除這則邀請，請確認儲存設定。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final invites = ref.watch(inviteLinkControllerProvider);

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF5F9FE), Color(0xFFDDE8F3)],
          ),
        ),
        child: SafeArea(
          child: SizedBox.expand(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: ListenableBuilder(
                        listenable: invites,
                        builder: (context, _) {
                          final hasInvite = invites.pendingRoute != null;
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '旅遊規劃 APP',
                                style: theme.textTheme.headlineMedium,
                              ),
                              const SizedBox(height: 12),
                              if (hasInvite) ...[
                                Text(
                                  '你收到一則旅伴邀請',
                                  style: theme.textTheme.titleLarge,
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  '登入後繼續加入。你會回到原本的邀請，先查看旅程與加入權限，再選擇是否加入。',
                                ),
                              ] else ...[
                                Text(
                                  '自己排行程，也能和旅伴一起改',
                                  style: theme.textTheme.titleLarge,
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  '按天安排景點、時間和備註。把旅程分享給朋友，可讓對方只看，或一起編輯。',
                                ),
                              ],
                              if (_errorMessage != null) ...[
                                const SizedBox(height: 12),
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    _errorMessage!,
                                    style: TextStyle(
                                      color: theme.colorScheme.error,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 22),
                              FilledButton.icon(
                                onPressed: _busy
                                    ? null
                                    : () => _signIn(invites),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                icon: _busy
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.g_mobiledata_rounded,
                                        size: 22,
                                      ),
                                label: const Text('以 Google 帳號登入'),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: _busy
                                    ? null
                                    : () => context.go('/sample'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                icon: const Icon(Icons.map_outlined),
                                label: const Text('先看範例行程（免登入）'),
                              ),
                              if (hasInvite)
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _leaveInvite(invites),
                                  child: const Text('略過這則邀請'),
                                ),
                              const DiagnosticButton(),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
