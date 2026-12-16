import 'dart:convert';

/// Builds a self-contained, HTML-escaped custody record for local printing.
String buildCustodyPrintableHtml({
  required Map<String, Object?> document,
  required List<Map<String, Object?>> items,
  required String documentTypeLabel,
  List<Map<String, Object?>> accessories = const [],
}) {
  String e(Object? value) => const HtmlEscape().convert(
        value == null || value.toString().trim().isEmpty
            ? '—'
            : value.toString(),
      );

  final rows = items.map((item) {
    return '<tr>'
        '<td>${e(item['device_name'])}</td>'
        '<td>${e(item['asset_number'])}</td>'
        '<td>${e(item['serial_number'])}</td>'
        '<td>${e(item['barcode'])}</td>'
        '<td>${e(item['action'])}</td>'
        '<td>${e(item['condition'])}</td>'
        '<td>${e(item['accessories'])}</td>'
        '<td>${e(item['notes'])}</td>'
        '</tr>';
  }).join();
  final accessoryRows = accessories.map((item) {
    return '<tr>'
        '<td>\${e(item['accessory_name'])}</td>'
        '<td>\${e(item['accessory_number'])}</td>'
        '<td>\${e(item['category'])}</td>'
        '<td>\${e(item['manufacturer'])}</td>'
        '<td>\${e(item['model'])}</td>'
        '<td>\${e(item['serial_number'])}</td>'
        '<td>\${e(item['movement_type'])}</td>'
        '<td>\${e(item['reason'])}</td>'
        '</tr>';
  }).join();

  return '''<!doctype html>
<html lang="ar" dir="rtl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${e(document['document_number'])}</title>
<style>
  *{box-sizing:border-box}
  body{font-family:Tahoma,Arial,sans-serif;color:#111;margin:28px;line-height:1.65}
  h1,h2,h3{text-align:center;margin:5px 0}
  h1{font-size:22px;margin-top:18px}
  .meta{display:grid;grid-template-columns:1fr 1fr;gap:7px 22px;margin:22px 0}
  .meta p{margin:0;padding:5px;border-bottom:1px solid #bbb}
  table{width:100%;border-collapse:collapse;margin:20px 0;font-size:12px}
  th,td{border:1px solid #555;padding:7px;text-align:right;vertical-align:top}
  th{background:#eee}
  tr{break-inside:avoid}
  .notes{border:1px solid #777;padding:10px;min-height:48px;margin-top:14px}
  .signatures{display:grid;grid-template-columns:repeat(3,1fr);gap:18px;margin-top:55px;break-inside:avoid}
  .signature{border-top:1px solid #222;padding-top:10px;min-height:90px;text-align:center}
  .signature span{display:block;margin-top:34px}
  .actions{text-align:center;margin-bottom:18px}
  button{font:inherit;padding:8px 22px}
  @page{size:A4 landscape;margin:12mm}
  @media print{body{margin:0}.actions{display:none}}
  @media screen and (max-width:800px){body{margin:12px}.meta{grid-template-columns:1fr}table{font-size:10px}th,td{padding:4px}}
</style>
</head>
<body>
<div class="actions"><button onclick="window.print()">طباعة المحضر / حفظ PDF</button></div>
<h2>وزارة الطوارئ وإدارة الكوارث</h2>
<h3>المركز الوطني للأرصاد الجوية — دائرة الاتصالات وتقانة المعلومات</h3>
<h1>محضر ${e(documentTypeLabel)}</h1>
<section class="meta">
  <p><b>رقم المحضر:</b> ${e(document['document_number'])}</p>
  <p><b>التاريخ:</b> ${e(document['document_date'])}</p>
  <p><b>الموظف المسلم منه:</b> ${e(document['employee_from'])}</p>
  <p><b>الموظف المستلم:</b> ${e(document['employee_to'])}</p>
  <p><b>المسؤول المنفذ:</b> ${e(document['issued_by'])}</p>
  <p><b>حالة المحضر:</b> ${e(document['status'])}</p>
</section>
<table>
<thead><tr>
<th>الجهاز</th><th>رقم الأصل</th><th>الرقم التسلسلي</th><th>الباركود</th>
<th>الإجراء</th><th>الحالة</th><th>الملحقات</th><th>ملاحظات الجهاز</th>
</tr></thead>
<tbody>${rows.isEmpty ? '<tr><td colspan="8">لا توجد أجهزة مرتبطة بهذا المحضر.</td></tr>' : rows}</tbody>
</table>
<h2>الملحقات المسجلة تفصيلياً</h2>
<table>
<thead><tr><th>الملحق</th><th>رقم الملحق</th><th>التصنيف</th><th>الشركة</th><th>الموديل</th><th>الرقم التسلسلي</th><th>الحركة</th><th>السبب</th></tr></thead>
<tbody>\${accessoryRows.isEmpty ? '<tr><td colspan="8">لا توجد حركات ملحقات مرتبطة بهذا المحضر.</td></tr>' : accessoryRows}</tbody>
</table>
<div class="notes"><b>ملاحظات المحضر:</b> ${e(document['notes'])}</div>
<section class="signatures">
  <div class="signature">توقيع المسلم<span>الاسم: __________________</span></div>
  <div class="signature">توقيع المستلم<span>الاسم: __________________</span></div>
  <div class="signature">توقيع المسؤول المنفذ<span>الاسم: __________________</span></div>
</section>
<p style="text-align:center;margin-top:26px;font-size:10px">مستند محلي صادر عن نظام إدارة الأصول والعهدة — © 2026</p>
</body>
</html>''';
}
