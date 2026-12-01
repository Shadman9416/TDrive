import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';

class TimelineScreen extends ConsumerWidget {
  const TimelineScreen({super.key});

  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  String _formatMonthKey(String key) {
    final parts = key.split('-');
    if (parts.length != 2) return key;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    if (year == null || month == null || month < 1 || month > 12) {
      return key;
    }
    return '${_months[month - 1]} $year';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timelineAsync = ref.watch(timelineProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Gallery')),
      body: timelineAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) {
          final message = error is BridgeException
              ? error.message
              : 'Something went wrong';
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(message),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () => ref.invalidate(timelineProvider),
                  child: const Text('Retry'),
                ),
              ],
            ),
          );
        },
        data: (timeline) {
          if (timeline.totalCount == 0 || timeline.buckets.isEmpty) {
            return const Center(child: Text('No photos yet'));
          }

          return CustomScrollView(
            slivers: [
              for (final bucket in timeline.buckets) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                    child: Text(
                      _formatMonthKey(bucket.key),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
                SliverGrid(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 2,
                    crossAxisSpacing: 2,
                    childAspectRatio: 1,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => Container(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest,
                    ),
                    childCount: bucket.count,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
