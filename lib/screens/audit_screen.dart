import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import '../utils/app_theme.dart';

class AuditScreen extends StatelessWidget {
  const AuditScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final logs = app.auditLogs;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'عدد عمليات التدقيق: ${logs.length}',
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: logs.isEmpty
                      ? null
                      : () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final result = await app.exportAuditLogsExcel();
                          if (!context.mounted) return;
                          final failed = result == null || result.startsWith('خطأ');
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                failed ? result ?? 'تعذر تصدير سجل التدقيق' : 'تم تجهيز ملف سجل التدقيق للمشاركة',
                              ),
                              backgroundColor: failed ? AppTheme.danger : null,
                            ),
                          );
                        },
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('تصدير Excel'),
                ),
              ],
            ),
          ),
          Expanded(
            child: logs.isEmpty
                ? const Center(
                    child: Text(
                      'لا يوجد سجل تدقيق بعد',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: logs.length,
                    itemBuilder: (_, i) {
                      final log = logs[i];
                      final dateParts = log.timestamp.split('T');
                      final date = dateParts.first;
                      final time = dateParts.length > 1 ? dateParts[1] : '';
                      final timeLabel = time.length >= 5 ? time.substring(0, 5) : time;
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: AppTheme.primary.withOpacity(0.1),
                            child: const Icon(Icons.history, color: AppTheme.primary, size: 20),
                          ),
                          title: Text(
                            log.action,
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                          ),
                          subtitle: Text(
                            '${log.details}\n${log.userName} • $date ${timeLabel.isEmpty ? '' : timeLabel}',
                          ),
                          isThreeLine: true,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
