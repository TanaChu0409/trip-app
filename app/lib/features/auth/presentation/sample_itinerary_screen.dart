import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// A static demo, not a live trip. No account, repositories, map requests,
/// or invitation data are needed to render it.
class SampleItineraryScreen extends StatelessWidget {
  const SampleItineraryScreen({super.key});

  static const _days = [
    (
      title: '第一天・港邊散步',
      stops: [
        (time: '09:30', name: '晨光碼頭', note: '在碼頭入口集合，先沿海散步。'),
        (time: '12:00', name: '藍灣小廚', note: '午餐後順路逛手作市集。'),
      ],
    ),
    (
      title: '第二天・山城慢遊',
      stops: [
        (time: '10:00', name: '風鈴小徑', note: '帶水，預留一小時走步道。'),
        (time: '15:00', name: '望海書店', note: '回程前留一點時間喝咖啡。'),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: () => context.go('/auth')),
        title: const Text('範例行程'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('藍灣兩日小旅行', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 8),
              const Text('這是虛構旅程，不包含任何帳號或私人行程。'),
              const SizedBox(height: 12),
              const Text('把景點按天排好，記下時間和備註。分享自己的旅程時，可以讓旅伴唯讀查看，或一起編輯。'),
              for (final day in _days) ...[
                const SizedBox(height: 20),
                Text(day.title, style: theme.textTheme.titleLarge),
                Card(
                  child: Column(
                    children: [
                      for (final stop in day.stops)
                        ListTile(
                          leading: Text(stop.time),
                          title: Text(stop.name),
                          subtitle: Text(stop.note),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () => context.go('/auth'),
                icon: const Icon(Icons.arrow_back),
                label: const Text('返回登入頁'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class InvalidInvitationScreen extends StatelessWidget {
  const InvalidInvitationScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('旅伴邀請')),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('這個邀請連結不完整或無效。請向旅程擁有者索取新連結。'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.go('/auth'),
              child: const Text('返回首頁'),
            ),
          ],
        ),
      ),
    ),
  );
}
