import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../services/local_auth_service.dart';
import '../services/local_repository.dart';
import '../services/local_custody_service.dart';
import '../services/asset_flow_api_client.dart';
import '../services/asset_flow_sync_service.dart';
import '../services/local_inventory_service.dart';
import '../services/local_network_service.dart';
import '../services/local_database.dart';
import '../utils/safe_csv.dart';

class LocalReportsScreen extends StatefulWidget {
  const LocalReportsScreen({super.key,required this.user, this.centralApi});
  final LocalUser user;
  final AssetFlowApiClient? centralApi;
  @override
  State<LocalReportsScreen> createState()=>_LocalReportsScreenState();
}
class _LocalReportsScreenState extends State<LocalReportsScreen>{
  final _repo=LocalRepository();
  final _custody=LocalCustodyService();
  final _inventory=LocalInventoryService();
  final _network=LocalNetworkService();
  final _search=TextEditingController();
  String _type='devices';
  bool _loading=true;
  List<Map<String,Object?>> _devices=[],_documents=[],_maintenance=[],_employees=[],_stockItems=[],_warehouses=[],_balances=[],_serials=[],_networkAssignments=[],_auditLogs=[];
  Map<String,String> _organizationSettings={};
  @override
  void initState(){super.initState();_load();_search.addListener(()=>setState((){}));}
  @override
  void dispose(){_search.dispose();super.dispose();}
  Future<void> _load()async{
    setState(()=>_loading=true);
    try{
      if (widget.centralApi != null) {
        final sync = await AssetFlowSyncService().synchronize(widget.centralApi!);
        if (sync.hasAlerts && mounted) {
          final details = [
            ...sync.warnings.take(2),
            ...sync.failures.take(2),
          ].join(' | ');
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('تنبيهات مزامنة بيانات التقارير: $details'),
          ));
        }
      }
      final v=await Future.wait([
        _repo.all('devices', actorId: widget.user.id, actorUsername: widget.user.username),
        _custody.documents(actorId: widget.user.id, actorUsername: widget.user.username),
        _repo.all('maintenance_tickets', actorId: widget.user.id, actorUsername: widget.user.username),
        _repo.all('employees', actorId: widget.user.id, actorUsername: widget.user.username),
        _inventory.items(actorId: widget.user.id, actorUsername: widget.user.username),
        _inventory.warehouses(actorId: widget.user.id, actorUsername: widget.user.username),
        _inventory.balances(actorId: widget.user.id, actorUsername: widget.user.username),
        _inventory.serials(actorId: widget.user.id, actorUsername: widget.user.username),
        _network.assignments(actorId: widget.user.id, username: widget.user.username),
        widget.user.isAdministrator ? _repo.auditLogs(actorId:widget.user.id,actorUsername:widget.user.username) : Future.value(<Map<String,Object?>>[]),
      ]);
      final settingsRows = await (await LocalDatabase.instance.database).query('app_settings');
      final organizationSettings = <String,String>{
        for (final row in settingsRows)
          row['key'].toString(): row['value']?.toString() ?? '',
      };
      if(mounted)setState((){_devices=v[0];_documents=v[1];_maintenance=v[2];_employees=v[3];_stockItems=v[4];_warehouses=v[5];_balances=v[6];_serials=v[7];_networkAssignments=v[8];_auditLogs=v[9];_organizationSettings=organizationSettings;});
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر تحميل التقارير: $e')));}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  String _v(Object? x)=>x?.toString().trim().isNotEmpty==true?x.toString():'—';
  Map<String,dynamic> _metadata(Map<String,Object?> row){
    try{
      final value=jsonDecode(row['data_json']?.toString()??'{}');
      if(value is Map<String,dynamic>)return value;
      if(value is Map)return Map<String,dynamic>.from(value);
    }catch(_){}
    return <String,dynamic>{};
  }
  String _deviceLabel(Object? id){
    for(final device in _devices){
      if(device['id']?.toString()==id?.toString()){
        final name=_v(device['name']);
        final number=_v(device['asset_number']);
        return number=='—'?name:name+' — '+number;
      }
    }
    return 'جهاز غير موجود ('+_v(id)+')';
  }
  Map<String,Object?>? _findById(List<Map<String,Object?>> rows,Object? id){
    for(final row in rows){if(row['id']?.toString()==id?.toString())return row;}
    return null;
  }
  String _typeName(String x)=>switch(x){'handover'=>'تسليم','return'=>'إرجاع','transfer'=>'نقل','replacement'=>'استبدال',_=>x};
  List<String> get _headers=>switch(_type){
    'devices'=>['رقم الأصل','اسم الأصل','الفئة','الشركة المصنعة','الطراز','الرقم التسلسلي','الموقع','الحالة','المستلم','نهاية الضمان'],
    'custody'=>['رقم المحضر','النوع','من الموظف','إلى الموظف','التاريخ','الحالة','المسؤول'],
    'maintenance'=>['رقم الطلب','الجهاز','الحالة','تاريخ البلاغ','الفني','تصنيف العطل','التشخيص','الإصلاح المنفذ','قطع التبديل','أجور الصيانة','تكلفة القطع','العملة'],
    'employees'=>['الرقم الوظيفي','اسم الموظف','القسم','المسمى الوظيفي','الهاتف','البريد الإلكتروني','الحالة'],
    'inventory'=>['رمز الصنف','اسم الصنف','الوحدة','الحد الأدنى','المستودع','الرصيد','آخر تحديث'],
    'serials'=>['الصنف','الرقم التسلسلي','المستودع','الحالة','الجهاز المرتبط','الموظف'],
    'audit'=>['المستخدم','العملية','نوع السجل','معرّف السجل','تفاصيل العملية','وقت التسجيل'],
    _=>['السويتش','رقم السويتش','المنفذ','الجهاز','رقم الأصل']
  };
  List<List<String>> get _rows{
    final rows=switch(_type){
      'devices'=>_devices.map((r){final m=_metadata(r);return [_v(r['asset_number']),_v(r['name']),_v(r['category']),_v(m['manufacturer']),_v(m['model']),_v(r['serial_number']),_v(r['location']),_v(r['status']),_v(r['assigned_employee']),_v(m['warranty_end'])];}).toList(),
      'custody'=>_documents.map((r)=>[_v(r['document_number']),_typeName(_v(r['document_type'])),_v(r['employee_from']),_v(r['employee_to']),_v(r['document_date']),_v(r['status']),_v(r['issued_by'])]).toList(),
      'maintenance'=>_maintenance.map((r){final m=_metadata(r);return [_v(r['ticket_number']),_deviceLabel(r['device_id']),_v(r['status']),_v(r['report_date']),_v(m['technician']),_v(m['failure_category']),_v(m['diagnosis']),_v(m['work_done']),_v(m['parts_used']),_v(m['labor_cost']),_v(m['parts_cost']),_v(m['currency'])];}).toList(),
      'employees'=>_employees.map((r)=>[_v(r['employee_number']),_v(r['full_name']),_v(r['department']),_v(r['job_title']),_v(r['phone']),_v(r['email']),_v(r['status'])]).toList(),
      'inventory'=>_balances.map((r){
        final item=_findById(_stockItems,r['item_id']);
        final warehouse=_findById(_warehouses,r['warehouse_id']);
        return [_v(item?['item_code']),_v(item?['name']),_v(item?['unit']),_v(item?['minimum_quantity']),_v(warehouse?['name']),_v(r['quantity']),_v(r['updated_at'])];
      }).toList(),
      'serials'=>_serials.map((r)=>[_v(r['item_name']),_v(r['serial_number']),_v(r['warehouse_name']),_v(r['status']),_v(r['device_name']),_v(r['assigned_employee'])]).toList(),
      'audit'=>_auditLogs.map((r)=>[_v(r['username']),_v(r['action']),_v(r['entity_type']),_v(r['entity_id']),_v(r['details_json']),_v(r['created_at'])]).toList(),
      _=>_networkAssignments.map((r)=>[_v(r['switch_name']),_v(r['switch_number']),_v(r['port_number']),_v(r['device_name']),_v(r['asset_number'])]).toList()
    };
    final q=_search.text.trim().toLowerCase();
    return q.isEmpty?rows:rows.where((r)=>r.any((v)=>v.toLowerCase().contains(q))).toList();
  }
  String _csv(String s)=>encodeSafeCsvCell(s);
  Future<void> _export()async{
    final content='\uFEFF'+_headers.map(_csv).join(',')+'\r\n'+_rows.map((r)=>r.map(_csv).join(',')).join('\r\n');
    try{
      final path=await FilePicker.saveFile(dialogTitle:'تصدير التقرير المحلي',fileName:'asset_flow_'+_type+'_report.csv',type:FileType.custom,allowedExtensions:['csv'],bytes:Uint8List.fromList(utf8.encode(content)));
      if(path!=null&&mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم حفظ التقرير: '+path)));
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('فشل التصدير: $e')));}
  }
  Future<void> _exportPrintable() async {
    String esc(String value)=>const HtmlEscape().convert(value);
    final orgName = _organizationSettings['organization_name']?.trim().isNotEmpty == true
        ? _organizationSettings['organization_name']!.trim()
        : 'إدارة الأصول والعهدة';
    final orgCode = _organizationSettings['organization_code']?.trim() ?? '';
    final orgAddress = _organizationSettings['organization_address']?.trim() ?? '';
    final orgPhone = _organizationSettings['organization_phone']?.trim() ?? '';
    final footer = _organizationSettings['document_footer']?.trim() ?? '';
    final orgDetails = [orgCode, orgAddress, orgPhone]
        .where((value) => value.isNotEmpty).join(' | ');
    final headers=_headers.map((h)=>'<th>'+esc(h)+'</th>').join();
    final body=_rows.map((row)=>'<tr>'+row.map((v)=>'<td>'+esc(v)+'</td>').join()+'</tr>').join();
    final html='<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><title>تقرير Asset Flow</title><style>body{font-family:Tahoma,Arial;margin:24px;color:#172033}h1,h2{text-align:center}p{color:#444}table{width:100%;border-collapse:collapse;margin-top:18px}th,td{border:1px solid #667085;padding:7px;text-align:right}th{background:#e9eef5}@media print{button{display:none}body{margin:12mm}}</style><body><button onclick="window.print()">طباعة</button><h1>'+esc(orgName)+'</h1><p>'+esc(orgDetails)+'</p><h2>تقرير إدارة الأصول والعهدة</h2><p>نوع التقرير: '+esc(_type)+' | تاريخ الإنشاء: '+esc(DateTime.now().toLocal().toString())+'</p><p>عدد السجلات المعروضة: '+_rows.length.toString()+'</p><table><thead><tr>'+headers+'</tr></thead><tbody>'+body+'</tbody></table><p>'+esc(footer)+'</p></body></html>';
    try {
      final path=await FilePicker.saveFile(
        dialogTitle:'حفظ التقرير للطباعة',
        fileName:'asset_flow_'+_type+'_report.html',
        type:FileType.custom,
        allowedExtensions:['html'],
        bytes:Uint8List.fromList(utf8.encode(html)),
      );
      if(path==null)return;
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:Text(kIsWeb
          ? 'تم تنزيل تقرير HTML. افتحه في المتصفح ثم اختر طباعة.'
          : 'تم حفظ التقرير. افتح ملف HTML ثم اختر طباعة أو Ctrl+P: '+path),
      ));
    } catch(e) {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر حفظ التقرير للطباعة: '+e.toString())));
    }
  }
  Widget _stat(String label,int n)=>SizedBox(width:165,child:Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('$n',style:Theme.of(context).textTheme.headlineMedium),Text(label)]))));
  @override
  Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Padding(padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Row(children:[Expanded(child:Text('التقارير والإحصاءات',style:Theme.of(context).textTheme.headlineSmall)),IconButton(onPressed:_load,icon:const Icon(Icons.refresh)),OutlinedButton.icon(onPressed:_loading?null:_exportPrintable,icon:const Icon(Icons.print_outlined),label:const Text('تقرير للطباعة')),FilledButton.icon(onPressed:_loading?null:_export,icon:const Icon(Icons.file_download_outlined),label:const Text('تصدير CSV'))]),
    Wrap(spacing:8,runSpacing:8,children:[
      _stat('إجمالي الأصول',_devices.length),
      _stat('الأصول المتاحة',_devices.where((d)=>d['status']=='متاح').length),
      _stat('بعهدة الموظفين',_devices.where((d)=>(d['assigned_employee']?.toString().trim().isNotEmpty??false)).length),
      _stat('محاضر العهدة',_documents.length),
      _stat('طلبات الصيانة',_maintenance.length),
      _stat('الموظفون',_employees.length),
      _stat('أصناف المخزون',_stockItems.length),
      _stat('الأرقام التسلسلية',_serials.length),
      _stat('منافذ الشبكة المسجلة',_networkAssignments.length),
      if(widget.user.isAdministrator)_stat('أحداث سجل التدقيق',_auditLogs.length),
    ]),
    const SizedBox(height:14),
    Row(children:[
      Expanded(child:DropdownButtonFormField<String>(value:_type,decoration:const InputDecoration(labelText:'نوع التقرير',border:OutlineInputBorder()),items:const[
        DropdownMenuItem(value:'devices',child:Text('الأصول والأجهزة')),
        DropdownMenuItem(value:'custody',child:Text('محاضر العهدة')),
        DropdownMenuItem(value:'maintenance',child:Text('الصيانة')),
        DropdownMenuItem(value:'employees',child:Text('الموظفون')),
        DropdownMenuItem(value:'inventory',child:Text('أرصدة المستودعات')),
        DropdownMenuItem(value:'serials',child:Text('الأصناف ذات الأرقام التسلسلية')),
        DropdownMenuItem(value:'network',child:Text('توصيلات منافذ السويتشات')),
        if(widget.user.isAdministrator) const DropdownMenuItem(value:'audit',child:Text('سجل التدقيق')),
      ],onChanged:(v)=>setState(()=>_type=v??'devices'))),
      const SizedBox(width:10),
      Expanded(child:TextField(controller:_search,decoration:const InputDecoration(labelText:'بحث داخل التقرير',prefixIcon:Icon(Icons.search),border:OutlineInputBorder()))),
    ]),
    const SizedBox(height:12),
    Expanded(child:_loading?const Center(child:CircularProgressIndicator()):_rows.isEmpty?const Center(child:Text('لا توجد نتائج مطابقة.')):Card(child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:SingleChildScrollView(child:DataTable(columns:_headers.map((h)=>DataColumn(label:Text(h))).toList(),rows:_rows.map((r)=>DataRow(cells:r.map((v)=>DataCell(SelectableText(v))).toList())).toList()))))),
  ])));
}
