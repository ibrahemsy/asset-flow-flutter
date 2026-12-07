import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import '../utils/app_theme.dart';
import '../utils/app_icons.dart';
import '../models/models.dart';
import '../utils/network_inventory_summary.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  bool _busy = false;
  String? _status;

  Future<bool> _confirmImport({
    required String title,
    required String description,
    required int count,
  }) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(
          '$description\n\nعدد السجلات: $count\n'
          'سيتم الحفظ في قاعدة SQLite المحلية ضمن عملية واحدة. '
          'عند حدوث تعارض أو خطأ تُلغى العملية كاملة دون استيراد جزئي. '
          'السجلات التي تحمل معرّفات موجودة قد يتم تحديثها.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('تأكيد الاستيراد'),
          ),
        ],
      ),
    );
    return approved == true;
  }

  void _showSnackBar(SnackBar snackBar) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(snackBar);
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'خطأ: $e');
      _showSnackBar(
        SnackBar(content: Text('خطأ: $e'), backgroundColor: AppTheme.danger),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final networkSummary = NetworkInventorySummary.from(
      switches: app.networkSwitches,
      networkCount: app.telecomNetworks.length,
      phoneCount: app.phoneDirectory.length,
    );

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            children: [
              const Row(
                children: [
                  Icon(AppIcons.reports, color: AppTheme.primary),
                  SizedBox(width: 8),
                  Text('التقارير والتصدير', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              const SizedBox(height: 12),

              // إحصائيات
              _ReportCard(
                title: 'ملخص الأجهزة',
                icon: AppIcons.devices,
                color: AppTheme.primary,
                rows: [
                  _ReportRow('الإجمالي', '${app.devices.length}'),
                  _ReportRow('مستودع', '${app.devices.where((d) => d.status == DeviceStatus.inWarehouse).length}'),
                  _ReportRow('مسلّمة', '${app.devices.where((d) => d.status == DeviceStatus.assignedEmployee || d.status == DeviceStatus.assignedDepartment).length}'),
                  _ReportRow('صيانة', '${app.devices.where((d) => d.status == DeviceStatus.inMaintenance).length}'),
                ],
              ),
              _ReportCard(
                title: 'العهدة والصيانة',
                icon: AppIcons.custody,
                color: const Color(0xFF7C3AED),
                rows: [
                  _ReportRow('بطاقات عهدة', '${app.custodyCards.length}'),
                  _ReportRow('بلاغات مفتوحة', '${app.tickets.where((t) => t.status != TicketStatus.closed && t.status != TicketStatus.repaired).length}'),
                  _ReportRow('سندات حركة', '${app.movements.length}'),
                ],
              ),

              _ReportCard(
                title: 'البنية التحتية للشبكة والاتصالات',
                icon: Icons.hub_rounded,
                color: const Color(0xFF0F766E),
                rows: [
                  _ReportRow('الشبكات المسجلة', '${networkSummary.networkCount}'),
                  _ReportRow('السويتشات المسجلة', '${networkSummary.switchCount}'),
                  _ReportRow('إجمالي سعة المنافذ', '${networkSummary.totalPorts}'),
                  _ReportRow('المنافذ المرتبطة بأجهزة', '${networkSummary.assignedPorts}'),
                  _ReportRow('المنافذ المتاحة حسب السعة', '${networkSummary.availablePorts}'),
                  _ReportRow('أرقام دليل الهواتف', '${networkSummary.phoneCount}'),
                ],
              ),

              const SizedBox(height: 8),
              const Text('تصدير Excel', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 8),
              _ActionTile(
                icon: Icons.table_chart_rounded,
                color: const Color(0xFF16A34A),
                title: 'تصدير الأجهزة',
                subtitle: 'ملف Excel بالأجهزة الحالية',
                onTap: _busy
                    ? null
                    : () => _run(() async {
                          final path = await app.exportDevicesExcel();
                          if (!mounted) return;
                          setState(() => _status = path != null && !path.startsWith('خطأ') ? 'تم التصدير: $path' : path);
                          if (path != null && !path.startsWith('خطأ')) {
                            _showSnackBar(const SnackBar(content: Text('تم حفظ/مشاركة الملف')));
                          }
                        }),
              ),
              _ActionTile(
                icon: Icons.badge_rounded,
                color: const Color(0xFF7C3AED),
                title: 'تصدير بطاقات العهدة',
                subtitle: 'Excel بالعهدة والمواد',
                onTap: _busy
                    ? null
                    : () => _run(() async {
                          final path = await app.exportCustodyExcel();
                          if (!mounted) return;
                          setState(() => _status = path);
                        }),
              ),
              _ActionTile(
                icon: Icons.swap_horiz_rounded,
                color: const Color(0xFF0D9488),
                title: 'تصدير سندات الحركة',
                subtitle: 'ملف Excel مستقل مع الاحتفاظ بمعرّفات الأجهزة المرتبطة',
                onTap: _busy ? null : () => _run(() async {
                  final path = await app.exportMovementsExcel();
                  if (!mounted) return;
                  setState(() => _status = path);
                  _showSnackBar(SnackBar(
                    content: Text(path != null && !path.startsWith('خطأ') ? 'تم تصدير الحركات' : path ?? 'فشل التصدير'),
                  ));
                }),
              ),
              _ActionTile(
                icon: Icons.build_circle_outlined,
                color: const Color(0xFFB45309),
                title: 'تصدير بلاغات الصيانة',
                subtitle: 'ملف Excel مستقل لبلاغات الصيانة',
                onTap: _busy ? null : () => _run(() async {
                  final path = await app.exportTicketsExcel();
                  if (!mounted) return;
                  setState(() => _status = path);
                  _showSnackBar(SnackBar(
                    content: Text(path != null && !path.startsWith('خطأ') ? 'تم تصدير بلاغات الصيانة' : path ?? 'فشل التصدير'),
                  ));
                }),
              ),
              _ActionTile(
                icon: Icons.fact_check_outlined,
                color: const Color(0xFF64748B),
                title: 'تصدير سجل التدقيق',
                subtitle: 'ملف Excel مستقل لتوثيق عمليات المستخدمين',
                onTap: _busy ? null : () => _run(() async {
                  final path = await app.exportAuditLogsExcel();
                  if (!mounted) return;
                  setState(() => _status = path);
                  _showSnackBar(SnackBar(
                    content: Text(path != null && !path.startsWith('خطأ') ? 'تم تصدير سجل التدقيق' : path ?? 'فشل التصدير'),
                  ));
                }),
              ),

              _ActionTile(
                icon: Icons.contacts_rounded,
                color: const Color(0xFF2563EB),
                title: 'تصدير دليل الهواتف',
                subtitle: 'ملف Excel مستقل مع أرقام الموظفين والأقسام والمكاتب',
                onTap: _busy ? null : () => _run(() async {
                  final path = await app.exportPhonesExcel();
                  if (!mounted) return;
                  setState(() => _status = path);
                  _showSnackBar(SnackBar(
                    content: Text(path != null && !path.startsWith('خطأ') ? 'تم تصدير دليل الهواتف' : path ?? 'فشل التصدير'),
                  ));
                }),
              ),
              _ActionTile(
                icon: Icons.wifi_tethering_rounded,
                color: const Color(0xFF0891B2),
                title: 'تصدير سجل الشبكات',
                subtitle: 'ملف Excel مستقل لنطاقات IP والبوابات والمواقع',
                onTap: _busy ? null : () => _run(() async {
                  final path = await app.exportNetworksExcel();
                  if (!mounted) return;
                  setState(() => _status = path);
                  _showSnackBar(SnackBar(
                    content: Text(path != null && !path.startsWith('خطأ') ? 'تم تصدير سجل الشبكات' : path ?? 'فشل التصدير'),
                  ));
                }),
              ),
              _ActionTile(
                icon: Icons.hub_rounded,
                color: const Color(0xFF0F766E),
                title: 'تصدير السويتشات والمنافذ',
                subtitle: 'ملف Excel مستقل يحافظ على ربط المنافذ بالأجهزة',
                onTap: _busy ? null : () => _run(() async {
                  final path = await app.exportNetworkSwitchesExcel();
                  if (!mounted) return;
                  setState(() => _status = path);
                  _showSnackBar(SnackBar(
                    content: Text(path != null && !path.startsWith('خطأ') ? 'تم تصدير السويتشات والمنافذ' : path ?? 'فشل التصدير'),
                  ));
                }),
              ),

              _ActionTile(
                icon: Icons.summarize_rounded,
                color: AppTheme.primary,
                title: 'تقرير Excel شامل',
                subtitle: 'أجهزة + عهدة + حركات + صيانة + هواتف + شبكات + سويتشات ومنافذ',
                onTap: _busy
                    ? null
                    : () => _run(() async {
                          final path = await app.exportFullExcel();
                          if (!mounted) return;
                          setState(() => _status = path);
                          _showSnackBar(
                            SnackBar(content: Text(path != null && !path.startsWith('خطأ') ? 'تم إنشاء التقرير الشامل' : path ?? 'فشل')),
                          );
                        }),
              ),

              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.offline_pin_outlined, color: AppTheme.success),
                  title: const Text('التصدير المحلي'),
                  subtitle: const Text('تُنشأ ملفات Excel مباشرة من قاعدة البيانات المحلية، دون إرسال بيانات الجرد إلى خدمات سحابية.'),
                ),
              ),

              const SizedBox(height: 16),
              const Text('استيراد من Excel', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 8),
              _ActionTile(
                icon: Icons.upload_file_rounded,
                color: AppTheme.accent,
                title: 'استيراد أجهزة من Excel',
                subtitle: 'اختيار ملف .xlsx',
                onTap: _busy
                    ? null
                    : () => _run(() async {
                          final res = await app.importDevicesExcel();
                          var result = res.message;
                          if (res.success && res.items.isNotEmpty) {
                            if (!mounted) return;
                            final approved = await _confirmImport(
                              title: 'تأكيد استيراد الأجهزة',
                              description: 'راجع الملف قبل المتابعة. سيتم التحقق من الأرقام التسلسلية والباركود وأرقام العهدة لمنع التكرار.',
                              count: res.items.length,
                            );
                            if (!approved) {
                              result = 'تم إلغاء الاستيراد بناءً على اختيارك.';
                            } else {
                              result = await app.importDevices(res.items);
                            }
                          }
                          if (!mounted) return;
                          setState(() => _status = '${res.message}\n$result');
                          _showSnackBar(
                            SnackBar(content: Text(result)),
                          );
                        }),
              ),
              _ActionTile(
                icon: Icons.upload_file_rounded,
                color: const Color(0xFF7C3AED),
                title: 'استيراد بطاقات عهدة من Excel',
                subtitle: 'اختيار ملف .xlsx',
                onTap: _busy
                    ? null
                    : () => _run(() async {
                          final res = await app.importCustodyExcel();
                          var result = res.message;
                          if (res.success && res.items.isNotEmpty) {
                            if (!mounted) return;
                            final approved = await _confirmImport(
                              title: 'تأكيد استيراد بطاقات العهدة',
                              description: 'راجع عدد البطاقات والمواد قبل المتابعة. سيتم التحقق من أرقام البطاقات ومنع الاستيراد الجزئي.',
                              count: res.items.length,
                            );
                            if (!approved) {
                              result = 'تم إلغاء الاستيراد بناءً على اختيارك.';
                            } else {
                              result = await app.importCustodyCards(res.items);
                            }
                          }
                          if (!mounted) return;
                          setState(() => _status = '${res.message}\n$result');
                          _showSnackBar(
                            SnackBar(content: Text(result)),
                          );
                        }),
              ),

              _ActionTile(
                icon: Icons.swap_horiz_rounded,
                color: const Color(0xFF0D9488),
                title: 'استيراد سندات الحركة من Excel',
                subtitle: 'يدعم ورقة الحركات في التقرير الشامل أو ملف الحركات',
                onTap: _busy ? null : () => _run(() async {
                  final res = await app.importMovementsExcel();
                  var result = res.message;
                  if (res.success && res.items.isNotEmpty) {
                    if (!mounted) return;
                    final approved = await _confirmImport(
                      title: 'تأكيد استيراد سندات الحركة',
                      description: 'سيتم فحص أرقام السندات ومنع التكرار قبل الحفظ.',
                      count: res.items.length,
                    );
                    result = approved
                        ? await app.importMovements(res.items)
                        : 'تم إلغاء الاستيراد.';
                  }
                  if (!mounted) return;
                  setState(() => _status = '${res.message}\n$result');
                  _showSnackBar(SnackBar(content: Text(result)));
                }),
              ),
              _ActionTile(
                icon: Icons.build_circle_outlined,
                color: const Color(0xFFB45309),
                title: 'استيراد بلاغات الصيانة من Excel',
                subtitle: 'يدعم ورقة الصيانة في التقرير الشامل أو ملف البلاغات',
                onTap: _busy ? null : () => _run(() async {
                  final res = await app.importTicketsExcel();
                  var result = res.message;
                  if (res.success && res.items.isNotEmpty) {
                    if (!mounted) return;
                    final approved = await _confirmImport(
                      title: 'تأكيد استيراد بلاغات الصيانة',
                      description: 'سيتم فحص أرقام البلاغات ومنع التكرار قبل الحفظ.',
                      count: res.items.length,
                    );
                    result = approved
                        ? await app.importTickets(res.items)
                        : 'تم إلغاء الاستيراد.';
                  }
                  if (!mounted) return;
                  setState(() => _status = '${res.message}\n$result');
                  _showSnackBar(SnackBar(content: Text(result)));
                }),
              ),

              _ActionTile(
                icon: Icons.phone_in_talk_outlined,
                color: const Color(0xFF2563EB),
                title: 'استيراد دليل الهواتف من Excel',
                subtitle: 'يدعم ورقة دليل الهواتف في التقرير الشامل',
                onTap: _busy ? null : () => _run(() async {
                  final res = await app.importPhonesExcel();
                  var result = res.message;
                  if (res.success && res.items.isNotEmpty) {
                    if (!mounted) return;
                    final approved = await _confirmImport(
                      title: 'تأكيد استيراد دليل الهواتف',
                      description: 'سيتم فحص أرقام الهواتف لمنع التكرار.',
                      count: res.items.length,
                    );
                    result = approved ? await app.importPhones(res.items) : 'تم إلغاء الاستيراد.';
                  }
                  if (!mounted) return;
                  setState(() => _status = '${res.message}\n$result');
                  _showSnackBar(SnackBar(content: Text(result)));
                }),
              ),
              _ActionTile(
                icon: Icons.hub_outlined,
                color: const Color(0xFF0F766E),
                title: 'استيراد بيانات الشبكات من Excel',
                subtitle: 'يدعم ورقة الشبكات في التقرير الشامل',
                onTap: _busy ? null : () => _run(() async {
                  final res = await app.importNetworksExcel();
                  var result = res.message;
                  if (res.success && res.items.isNotEmpty) {
                    if (!mounted) return;
                    final approved = await _confirmImport(
                      title: 'تأكيد استيراد الشبكات',
                      description: 'سيتم حفظ بيانات الشبكات المستوردة دفعة واحدة.',
                      count: res.items.length,
                    );
                    result = approved ? await app.importNetworks(res.items) : 'تم إلغاء الاستيراد.';
                  }
                  if (!mounted) return;
                  setState(() => _status = '${res.message}\n$result');
                  _showSnackBar(SnackBar(content: Text(result)));
                }),
              ),

              _ActionTile(
                icon: Icons.settings_input_component_outlined,
                color: const Color(0xFF7C3AED),
                title: 'استيراد السويتشات والمنافذ من Excel',
                subtitle: 'استيراد ورقة السويتشات والمنافذ مع ربط الأجهزة',
                onTap: _busy ? null : () => _run(() async {
                  final res = await app.importNetworkSwitchesExcel();
                  var result = res.message;
                  if (res.success && res.items.isNotEmpty) {
                    if (!mounted) return;
                    final approved = await _confirmImport(
                      title: 'تأكيد استيراد السويتشات',
                      description: 'سيتم التحقق من أرقام السويتشات وسعة المنافذ وعدم تكرار المنفذ أو ربط الجهاز أكثر من مرة.',
                      count: res.items.length,
                    );
                    result = approved ? await app.importNetworkSwitches(res.items) : 'تم إلغاء الاستيراد.';
                  }
                  if (!mounted) return;
                  setState(() => _status = '${res.message}\n$result');
                  _showSnackBar(SnackBar(content: Text(result)));
                }),
              ),
              if (_status != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.primary.withOpacity(0.2)),
                  ),
                  child: Text(_status!, style: const TextStyle(fontSize: 12)),
                ),
              ],
            ],
          ),
          if (_busy)
            Container(
              color: Colors.black26,
              child: const Center(
                child: Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text('جارٍ التنفيذ...'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

}
class _ActionTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _ActionTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: SectionIcon(icon: icon, color: color, size: 42),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 11)),
        trailing: const Icon(Icons.chevron_left_rounded),
        onTap: onTap,
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color color;
  final List<_ReportRow> rows;

  const _ReportCard({required this.title, required this.icon, required this.color, required this.rows});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 8),
                Text(title, style: TextStyle(fontWeight: FontWeight.bold, color: color)),
              ],
            ),
            const Divider(height: 16),
            ...rows.map((r) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(r.label, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
                      Text(r.value, style: const TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                )),
          ],
        ),
      ),
    );
  }
}

class _ReportRow {
  final String label;
  final String value;
  const _ReportRow(this.label, this.value);
}
