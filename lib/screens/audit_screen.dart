import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../providers/app_provider.dart';
import '../utils/app_theme.dart';

class AuditScreen extends StatefulWidget {
  const AuditScreen({super.key});

  @override
  State<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends State<AuditScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<AuditLog> _filterLogs(List<AuditLog> logs) {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return logs;
    return logs.where((log) {
      final searchable = [
        log.action,
        log.entity,
        log.entityId,
        log.userName,
        log.userEmail,
        log.timestamp,
        log.details,
      ].join(' ').toLowerCase();
      return searchable.contains(query);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final logs = app.auditLogs;
    final visibleLogs = _filterLogs(logs);

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'المعروض ${visibleLogs.length} من ${logs.length} عملية',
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
                const SizedBox(height: 8),
                TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    hintText: 'ابحث بالعملية أو المستخدم أو نوع السجل أو التفاصيل...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'مسح البحث',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.close),
                          ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: visibleLogs.isEmpty
                ? Center(
                    child: Text(
                      logs.isEmpty
                          ? 'لا يوجد سجل تدقيق بعد'
                          : 'لا توجد نتائج مطابقة للبحث',
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: visibleLogs.length,
                    itemBuilder: (_, i) {
                      final log = visibleLogs[i];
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
