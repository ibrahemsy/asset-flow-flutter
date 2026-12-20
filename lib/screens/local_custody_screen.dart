import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import '../services/asset_flow_api_client.dart';
import '../services/asset_flow_sync_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../services/local_custody_service.dart';
import '../services/local_accessory_service.dart';
import '../services/local_auth_service.dart';
import '../utils/local_custody_document_html.dart';

class LocalCustodyScreen extends StatefulWidget {
  const LocalCustodyScreen({super.key, required this.user, this.centralApi});
  final LocalUser user;
  final AssetFlowApiClient? centralApi;
  @override
  State<LocalCustodyScreen> createState()=>_LocalCustodyScreenState();
}
class _LocalCustodyScreenState extends State<LocalCustodyScreen> {
  final _service=LocalCustodyService();
  final _accessoryService=LocalAccessoryService();
  List<Map<String,Object?>> _documents=[];
  bool _loading=true;
  bool get _canOperate=>widget.user.isAdministrator||widget.user.role=='technician';
  @override
  void initState(){super.initState();_reload();}
  Future<void> _reload() async {
    setState(()=>_loading=true);
    try{final rows=await _service.documents(actorId:widget.user.id,actorUsername:widget.user.username);if(mounted)setState(()=>_documents=rows);}
    catch(e){_message('تعذر تحميل محاضر العهدة: '+e.toString());}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  void _message(String value){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));}
  String _type(String? type)=>switch(type){'handover'=>'تسليم عهدة','return'=>'إرجاع عهدة','transfer'=>'نقل عهدة','replacement'=>'استبدال جهاز',_=>'عملية عهدة'};

  Future<void> _refreshAfterCentralOperation() async {
    final api = widget.centralApi;
    if (api != null) {
      final summary = await AssetFlowSyncService().synchronize(api);
      if (summary.hasAlerts) {
        final details = [
          ...summary.warnings.take(2),
          ...summary.failures.take(2),
        ].join(' | ');
        _message('تم حفظ المعاملة مركزياً، لكن توجد تنبيهات مزامنة: $details');
      }
    }
    await _reload();
  }

  Future<void> _newOperation(String type) async {
    if (!_canOperate) { _message('هذه العملية تتطلب صلاحية مدير أو فني.'); return; }
    late final List<Map<String,Object?>> all, employees;
    try{all=await _service.devices(actorId:widget.user.id,actorUsername:widget.user.username);employees=await _service.employees(actorId:widget.user.id,actorUsername:widget.user.username);}catch(e){_message('تعذر تحميل قوائم الأجهزة والموظفين: '+e.toString());return;}
    if(!mounted)return;
    final accessories=TextEditingController(),notes=TextEditingController();
    final accessoryByDevice=<String,TextEditingController>{};
    final selected=<String>{};
    String? fromEmployeeId,toEmployeeId;var condition='سليم';
    final employeeById={for(final e in employees)e['id'].toString():e};
    final employeeOptions=employees.where((e)=>(e['id']?.toString()??'').isNotEmpty).toList();
    final activeEmployeeOptions=employeeOptions.where((e)=>e['status']?.toString()=='active').toList();
    final options=type=='handover'?all.where((d)=>d['assigned_employee_id']==null&&(d['assigned_employee']?.toString().trim().isEmpty??true)&&(d['status']=='متاح')).toList():all;
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:Text(_type(type)),
      content:SizedBox(width:590,height:550,child:Column(children:[
        if(type=='return'||type=='transfer')Padding(padding:const EdgeInsets.only(bottom:10),child:DropdownButtonFormField<String>(value:fromEmployeeId,decoration:const InputDecoration(labelText:'اختيار الموظف الحالي من دليل الموظفين',border:OutlineInputBorder()),items:employeeOptions.map((e)=>DropdownMenuItem(value:e['id'].toString(),child:Text(e['full_name'].toString()+' — '+e['employee_number'].toString()))).toList(),onChanged:(v)=>setLocal((){fromEmployeeId=v;selected.clear();}))),
        if(type=='handover'||type=='transfer')Padding(padding:const EdgeInsets.only(bottom:10),child:DropdownButtonFormField<String>(value:toEmployeeId,decoration:const InputDecoration(labelText:'اختيار الموظف المستلم من دليل الموظفين',border:OutlineInputBorder()),items:activeEmployeeOptions.map((e)=>DropdownMenuItem(value:e['id'].toString(),child:Text(e['full_name'].toString()+' — '+e['employee_number'].toString()))).toList(),onChanged:(v)=>setLocal(()=>toEmployeeId=v))),
        if(type=='handover'||type=='return'||type=='transfer')Padding(padding:const EdgeInsets.only(bottom:10),child:TextField(controller:accessories,decoration:InputDecoration(labelText:type=='handover'?'الملحقات المسلّمة':type=='return'?'الملحقات المُعادة':'الملحقات المنقولة مع العهدة',border:const OutlineInputBorder()))),
        if(type=='return')Padding(padding:const EdgeInsets.only(bottom:10),child:DropdownButtonFormField<String>(value:condition,decoration:const InputDecoration(labelText:'حالة الجهاز عند الإرجاع',border:OutlineInputBorder()),items:['سليم','يحتاج فحص','متضرر'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>setLocal(()=>condition=v??'سليم'))),
        Align(alignment:Alignment.centerRight,child:Text('الأجهزة المختارة: '+selected.length.toString())),
        Builder(builder:(context){
          final eligibleDevices = type=='handover'
              ? options
              : options.where((d)=>(d['assigned_employee_id']?.toString()??'')==fromEmployeeId && fromEmployeeId!=null).toList();
          return Expanded(child:eligibleDevices.isEmpty
            ? Center(child:Text((type=='return'||type=='transfer')&&fromEmployeeId==null
                ? 'اختر الموظف الحالي أولاً لعرض أجهزته.'
                : 'لا توجد أجهزة مطابقة لهذا الموظف.'))
            : ListView.builder(itemCount:eligibleDevices.length,itemBuilder:(_,i){
          final d=eligibleDevices[i],id=d['id'].toString(),assigned=d['assigned_employee']?.toString()??'';
          final eligible=type=='handover'||(fromEmployeeId!=null&&d['assigned_employee_id']?.toString()==fromEmployeeId);
          final isSelected=selected.contains(id);
          return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            CheckboxListTile(value:isSelected,onChanged:eligible?(v)=>setLocal((){
              if(v==true){selected.add(id);accessoryByDevice.putIfAbsent(id,TextEditingController.new);}
              else{selected.remove(id);}
            }):null,
              title:Text(d['name']?.toString()??'جهاز'),
              subtitle:Text((d['asset_number']??'بلا رقم').toString()+' • '+(assigned.isEmpty?'متاح':'بعهدة '+assigned)),dense:true),
            if(isSelected&& (type=='handover'||type=='return'||type=='transfer'))
              Padding(padding:const EdgeInsetsDirectional.only(start:48,end:12,bottom:8),
                child:TextField(controller:accessoryByDevice.putIfAbsent(id,TextEditingController.new),
                  decoration:const InputDecoration(labelText:'ملحقات هذا الجهاز تحديداً',hintText:'مثال: شاحن، حقيبة، فأرة',border:OutlineInputBorder(),isDense:true))),
          ]);
        }));
        }),
        TextField(controller:notes,maxLines:2,decoration:const InputDecoration(labelText:'ملاحظات المحضر',border:OutlineInputBorder())),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:(){
        if(selected.isEmpty){ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content:Text('اختر جهازاً واحداً على الأقل.')));return;}
        if((type=='return'||type=='transfer')&&fromEmployeeId==null){ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content:Text('أدخل اسم الموظف الحالي.')));return;}
        if((type=='handover'||type=='transfer')&&toEmployeeId==null){ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content:Text('أدخل اسم الموظف المستلم.')));return;}
        Navigator.pop(ctx,true);
      },child:const Text('إنشاء المحضر'))],
    )));
    if(ok==true){
      try{
        final central = widget.centralApi;
        String number;
        final effectiveNotes = notes.text.trim();
        final accessoriesByDevice = <String, String>{
          for (final id in selected)
            if ((accessoryByDevice[id]?.text.trim() ?? '').isNotEmpty)
              id: accessoryByDevice[id]!.text.trim(),
        };
        if (central != null) {
          Map<String, dynamic> result;
          if (type == 'handover') {
            result = await central.handoverAssets(
              employeeToId: toEmployeeId!,
              deviceIds: selected.toList(),
              conditionOnIssue: condition == 'سليم' ? 'good' : condition,
              notes: effectiveNotes,
              accessories: accessories.text.trim(),
              accessoriesByDevice: accessoriesByDevice,
            );
          } else if (type == 'return') {
            result = await central.returnAssets(
              employeeFromId: fromEmployeeId!,
              deviceIds: selected.toList(),
              conditionOnReturn: condition == 'سليم' ? 'good' : condition,
              notes: effectiveNotes,
              accessories: accessories.text.trim(),
              accessoriesByDevice: accessoriesByDevice,
            );
          } else {
            result = await central.transferAssets(
              employeeFromId: fromEmployeeId!,
              employeeToId: toEmployeeId!,
              deviceIds: selected.toList(),
              conditionOnIssue: condition == 'سليم' ? 'good' : condition,
              notes: effectiveNotes,
              accessories: accessories.text.trim(),
              accessoriesByDevice: accessoriesByDevice,
            );
          }
          number = result['documentNumber']?.toString() ?? result['id'].toString();
          await _refreshAfterCentralOperation();
        } else {
          if(type=='handover')number=await _service.handover(employee:employeeById[toEmployeeId]!['full_name'].toString(),employeeId:toEmployeeId!,deviceIds:selected.toList(),actorId:widget.user.id,actorUsername:widget.user.username,accessories:accessories.text.trim(),accessoriesByDevice:{for(final id in selected)if((accessoryByDevice[id]?.text.trim()??'').isNotEmpty)id:accessoryByDevice[id]!.text.trim()},notes:notes.text.trim());
          else if(type=='return')number=await _service.returnDevices(employee:employeeById[fromEmployeeId]!['full_name'].toString(),employeeId:fromEmployeeId!,deviceIds:selected.toList(),actorId:widget.user.id,actorUsername:widget.user.username,condition:condition,accessories:accessories.text.trim(),accessoriesByDevice:{for(final id in selected)if((accessoryByDevice[id]?.text.trim()??'').isNotEmpty)id:accessoryByDevice[id]!.text.trim()},notes:notes.text.trim());
          else number=await _service.transfer(fromEmployee:employeeById[fromEmployeeId]!['full_name'].toString(),toEmployee:employeeById[toEmployeeId]!['full_name'].toString(),fromEmployeeId:fromEmployeeId!,toEmployeeId:toEmployeeId!,deviceIds:selected.toList(),actorId:widget.user.id,actorUsername:widget.user.username,accessories:accessories.text.trim(),accessoriesByDevice:{for(final id in selected)if((accessoryByDevice[id]?.text.trim()??'').isNotEmpty)id:accessoryByDevice[id]!.text.trim()},notes:notes.text.trim());
          await _reload();
        }
        _message('تم تنفيذ العملية وإنشاء المحضر '+number);
      }catch(e){_message('لم تتم العملية: '+e.toString());}
    }
    for(final controller in accessoryByDevice.values){controller.dispose();}
    accessories.dispose();notes.dispose();
  }

  Future<void> _replace() async {
    if (!_canOperate) { _message('استبدال الأجهزة يتطلب صلاحية مدير أو فني.'); return; }
    late final List<Map<String,Object?>> all, employees;
    try{all=await _service.devices(actorId:widget.user.id,actorUsername:widget.user.username);employees=await _service.employees(actorId:widget.user.id,actorUsername:widget.user.username);}catch(e){_message('تعذر تحميل الأجهزة والموظفين للاستبدال: '+e.toString());return;}
    if(!mounted)return;
    final employeeNumbers={for(final e in employees)e['id'].toString():e['employee_number'].toString()};
    final oldDevices=all.where((d)=>(d['assigned_employee_id']?.toString().isNotEmpty??false)).toList();
    final newDevices=all.where((d)=>(d['assigned_employee_id']==null)&&(d['assigned_employee']?.toString().trim().isEmpty??true)&&(d['status']=='متاح')).toList();
    String? oldId,newId;var condition='سليم';final oldAccessories=TextEditingController(),newAccessories=TextEditingController(),notes=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:const Text('استبدال جهاز بعهدة موظف'),
      content:SizedBox(width:480,child:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(value:oldId,decoration:const InputDecoration(labelText:'الجهاز القديم',border:OutlineInputBorder()),items:oldDevices.map((d)=>DropdownMenuItem(value:d['id'].toString(),child:Text(d['name'].toString()+' — '+d['assigned_employee'].toString()+' • '+(employeeNumbers[d['assigned_employee_id']?.toString()]??'رقم موظف غير متاح')))).toList(),onChanged:(v)=>setLocal(()=>oldId=v)),
        const SizedBox(height:12),
        DropdownButtonFormField<String>(value:newId,decoration:const InputDecoration(labelText:'الجهاز البديل المتاح',border:OutlineInputBorder()),items:newDevices.map((d)=>DropdownMenuItem(value:d['id'].toString(),child:Text(d['name'].toString()+' — '+(d['asset_number']??'').toString()))).toList(),onChanged:(v)=>setLocal(()=>newId=v)),
        const SizedBox(height:12),DropdownButtonFormField<String>(value:condition,decoration:const InputDecoration(labelText:'حالة الجهاز القديم عند الاستبدال',border:OutlineInputBorder()),items:['سليم','يحتاج فحص','متضرر'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>setLocal(()=>condition=v??'سليم')),
        const SizedBox(height:12),TextField(controller:oldAccessories,decoration:const InputDecoration(labelText:'ملحقات الجهاز القديم المُعادة',border:OutlineInputBorder())),
        const SizedBox(height:12),TextField(controller:newAccessories,decoration:const InputDecoration(labelText:'ملحقات الجهاز البديل المُسلّمة',border:OutlineInputBorder())),
        const SizedBox(height:12),TextField(controller:notes,decoration:const InputDecoration(labelText:'ملاحظات',border:OutlineInputBorder())),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:oldId!=null&&newId!=null?()=>Navigator.pop(ctx,true):null,child:const Text('تنفيذ الاستبدال'))],
    )));
    if(ok==true){
      try{
        final old=oldDevices.firstWhere((d)=>d['id']==oldId);
        final central = widget.centralApi;
        String number;
        if (central != null) {
          final result = await central.replaceAsset(
            employeeToId: old['assigned_employee_id'].toString(),
            oldDeviceId: oldId!,
            newDeviceId: newId!,
            conditionOnIssue: 'good',
            conditionOnReturn: condition == 'سليم' ? 'good' : condition,
            notes: notes.text.trim(),
            oldAccessories: oldAccessories.text.trim(),
            newAccessories: newAccessories.text.trim(),
          );
          number = result['documentNumber']?.toString() ?? result['id'].toString();
          await _refreshAfterCentralOperation();
        } else {
          number=await _service.replaceDevice(employee:old['assigned_employee'].toString(),employeeId:old['assigned_employee_id']?.toString(),oldDeviceId:oldId!,newDeviceId:newId!,actorId:widget.user.id,actorUsername:widget.user.username,condition:condition,oldAccessories:oldAccessories.text.trim(),newAccessories:newAccessories.text.trim(),notes:notes.text.trim());
          await _reload();
        }
        _message('تم الاستبدال وإنشاء المحضر '+number);
      }catch(e){_message('تعذر الاستبدال: '+e.toString());}
    }
    oldAccessories.dispose();newAccessories.dispose();notes.dispose();
  }


  Future<void> _manageAccessories() async {
    if (!_canOperate) { _message('إدارة الملحقات تتطلب صلاحية مدير أو فني.'); return; }
    late final List<Map<String,Object?>> all, devices;
    try { all=await _accessoryService.accessories(actorId:widget.user.id,actorUsername:widget.user.username); devices=await _service.devices(actorId:widget.user.id,actorUsername:widget.user.username); }
    catch(e) { _message('تعذر تحميل الملحقات: '+e.toString()); return; }
    if(!mounted)return;
    var operation='attach';
    String? accessoryId,oldId,newId,deviceId;
    final reason=TextEditingController();
    final available=all.where((a)=>a['status']=='available').toList();
    final attached=all.where((a)=>a['status']=='attached').toList();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:const Text('إدارة ملحقات الأجهزة'),
      content:SizedBox(width:520,child:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(
          value:operation,
          decoration:const InputDecoration(labelText:'العملية',border:OutlineInputBorder()),
          items:const [
            DropdownMenuItem(value:'attach',child:Text('إلحاق ملحق بجهاز')),
            DropdownMenuItem(value:'detach',child:Text('فصل ملحق عن جهاز')),
            DropdownMenuItem(value:'replace',child:Text('استبدال ملحق بآخر')),
          ],
          onChanged:(v)=>setLocal((){operation=v??'attach';accessoryId=null;oldId=null;newId=null;deviceId=null;}),
        ),
        if(operation=='attach') ...[
          const SizedBox(height:10),
          DropdownButtonFormField<String>(
            value:accessoryId,isExpanded:true,
            decoration:const InputDecoration(labelText:'الملحق المتاح',border:OutlineInputBorder()),
            items:available.map((a)=>DropdownMenuItem(value:a['id'].toString(),child:Text(a['name'].toString()+' — '+a['accessory_number'].toString()))).toList(),
            onChanged:(v)=>setLocal(()=>accessoryId=v),
          ),
          const SizedBox(height:10),
          DropdownButtonFormField<String>(
            value:deviceId,isExpanded:true,
            decoration:const InputDecoration(labelText:'الجهاز / الأصل',border:OutlineInputBorder()),
            items:devices.map((d)=>DropdownMenuItem(value:d['id'].toString(),child:Text(d['name'].toString()+' — '+(d['asset_number']??'بلا رقم').toString()))).toList(),
            onChanged:(v)=>setLocal(()=>deviceId=v),
          ),
        ],
        if(operation!='attach') ...[
          const SizedBox(height:10),
          DropdownButtonFormField<String>(
            value:oldId,isExpanded:true,
            decoration:const InputDecoration(labelText:'الملحق المرتبط حالياً',border:OutlineInputBorder()),
            items:attached.map((a)=>DropdownMenuItem(value:a['id'].toString(),child:Text(a['name'].toString()+' — '+a['accessory_number'].toString()))).toList(),
            onChanged:(v)=>setLocal(()=>oldId=v),
          ),
        ],
        if(operation=='replace') ...[
          const SizedBox(height:10),
          DropdownButtonFormField<String>(
            value:newId,isExpanded:true,
            decoration:const InputDecoration(labelText:'الملحق البديل المتاح',border:OutlineInputBorder()),
            items:available.map((a)=>DropdownMenuItem(value:a['id'].toString(),child:Text(a['name'].toString()+' — '+a['accessory_number'].toString()))).toList(),
            onChanged:(v)=>setLocal(()=>newId=v),
          ),
        ],
        const SizedBox(height:10),
        TextField(controller:reason,decoration:const InputDecoration(labelText:'سبب العملية',border:OutlineInputBorder())),
      ])),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
        FilledButton(onPressed:(){
          if(reason.text.trim().isEmpty || (operation=='attach' && (accessoryId==null||deviceId==null)) || (operation!='attach' && oldId==null) || (operation=='replace' && newId==null)) {
            ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content:Text('أكمل جميع الحقول المطلوبة.')));
            return;
          }
          Navigator.pop(ctx,true);
        },child:const Text('تنفيذ')),
      ],
    )));
    if(ok==true){
      try{
        final central = widget.centralApi;
        if (central != null) {
          if (operation == 'attach') {
            await central.accessoryAction(accessoryId!, action: 'attach', deviceId: deviceId, reason: reason.text.trim());
          } else if (operation == 'detach') {
            await central.accessoryAction(oldId!, action: 'detach', reason: reason.text.trim());
          } else {
            await central.accessoryAction(
              oldId!,
              action: 'replace',
              replacementAccessoryId: newId,
              reason: reason.text.trim(),
            );
          }
          await _refreshAfterCentralOperation();
        } else {
          if(operation=='attach'){
            await _accessoryService.attachToDevice(accessoryId:accessoryId!,deviceId:deviceId!,actorId:widget.user.id,actorUsername:widget.user.username,reason:reason.text.trim());
          }else if(operation=='detach'){
            await _accessoryService.detachFromDevice(accessoryId:oldId!,actorId:widget.user.id,actorUsername:widget.user.username,reason:reason.text.trim());
          }else{
            final old=attached.firstWhere((a)=>a['id']==oldId);
            await _accessoryService.replaceOnDevice(oldAccessoryId:oldId!,newAccessoryId:newId!,deviceId:old['device_id'].toString(),actorId:widget.user.id,actorUsername:widget.user.username,reason:reason.text.trim());
          }
          await _reload();
        }
        _message('تم تحديث ارتباط الملحق وحفظ سجل الحركة.');
      }catch(e){_message('لم تتم العملية: '+e.toString());}
    }
    reason.dispose();
  }

  Future<void> _viewDocument(Map<String,Object?> doc) async {
    late final List<Map<String,Object?>> rows, accessoryRows;
    try{
      rows=await _service.documentItems(doc['id'].toString(),actorId:widget.user.id,actorUsername:widget.user.username);
      accessoryRows=await _service.documentAccessories(doc['id'].toString(),actorId:widget.user.id,actorUsername:widget.user.username);
    }catch(e){_message('تعذر فتح المحضر: '+e.toString());return;}
    if(!mounted)return;
    final b=StringBuffer()
      ..writeln('وزارة الطوارئ وإدارة الكوارث')
      ..writeln('المركز الوطني للأرصاد الجوية — دائرة الاتصالات وتقانة المعلومات')
      ..writeln('محضر '+_type(doc['document_type']?.toString()))
      ..writeln('رقم المحضر: '+doc['document_number'].toString())
      ..writeln('التاريخ: '+doc['document_date'].toString())
      ..writeln('الموظف المسلم منه: '+(doc['employee_from']??'—').toString())
      ..writeln('الموظف المستلم: '+(doc['employee_to']??'—').toString())
      ..writeln('المسؤول المنفذ: '+(doc['issued_by']??'—').toString())
      ..writeln('الأجهزة:');
    for(final r in rows){b.writeln('- '+r['device_name'].toString()+' | رقم الأصل: '+(r['asset_number']??'—').toString()+' | تسلسلي: '+(r['serial_number']??'—').toString()+' | الإجراء: '+r['action'].toString()+' | الحالة: '+(r['condition']??'—').toString()+' | الملحقات: '+(r['accessories']??'—').toString());}
    if(accessoryRows.isNotEmpty){
      b.writeln('سجل الملحقات المسجلة تفصيلياً:');
      for(final a in accessoryRows){
        b.writeln('- '+a['accessory_name'].toString()+' | رقم الملحق: '+a['accessory_number'].toString()+' | النوع: '+a['category'].toString()+' | الموديل: '+(a['model']??'—').toString()+' | الرقم التسلسلي: '+(a['serial_number']??'—').toString()+' | الحركة: '+a['movement_type'].toString()+' | السبب: '+a['reason'].toString());
      }
    }
    b..writeln('ملاحظات: '+(doc['notes']??'—').toString())..writeln('')..writeln('توقيع المسلم: ____________________')..writeln('توقيع المستلم: ____________________')..writeln('توقيع المسؤول: ____________________');
    if(!mounted)return;
    showDialog(context:context,builder:(ctx)=>AlertDialog(title:Text('محضر '+doc['document_number'].toString()),content:SizedBox(width:620,child:SingleChildScrollView(child:SelectableText(b.toString(),textDirection:TextDirection.rtl))),actions:[
      TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق')),
      FilledButton.icon(onPressed:()=>_exportPrintable(doc,rows,accessoryRows),icon:const Icon(Icons.print),label:const Text('حفظ نسخة للطباعة')),
    ]));
  }

  Future<void> _exportPrintable(Map<String,Object?> doc,List<Map<String,Object?>> rows,List<Map<String,Object?>> accessoryRows) async {
    final html=buildCustodyPrintableHtml(
      document:doc,
      items:rows,
      accessories:accessoryRows,
      documentTypeLabel:_type(doc['document_type']?.toString()),
    );
    final fileName='asset_flow_custody_'+doc['document_number'].toString()+'.html';
    try{
      if(kIsWeb){
        await FilePicker.saveFile(
          dialogTitle:'تنزيل محضر العهدة للطباعة',
          fileName:fileName,
          type:FileType.custom,
          allowedExtensions:['html'],
          bytes:Uint8List.fromList(utf8.encode(html)),
        );
        if(mounted)_message('تم تنزيل محضر العهدة. افتح الملف في المتصفح ثم اختر طباعة أو حفظ PDF.');
        return;
      }

      final path=await FilePicker.saveFile(
        dialogTitle:'حفظ محضر العهدة للطباعة',
        fileName:fileName,
        type:FileType.custom,
        allowedExtensions:['html'],
      );
      if(path==null)return;
      await File(path).writeAsString(html,flush:true);
      _message('تم حفظ المحضر. افتح ملف HTML ثم اختر طباعة أو حفظ PDF.');
    }catch(e){_message('تعذر حفظ المحضر للطباعة: '+e.toString());}
  }

  @override
  Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Scaffold(
    appBar:AppBar(title:const Text('إدارة العهدة ومحاضر التسليم'),actions:[IconButton(onPressed:_reload,icon:const Icon(Icons.refresh))]),
    body:_loading?const Center(child:CircularProgressIndicator()):Column(children:[
      if(!_canOperate)const Padding(padding:EdgeInsets.all(12),child:Text('صلاحية عرض المحاضر فقط — عمليات التسليم والإرجاع والنقل متاحة للمدير والفني.')),
      Padding(padding:const EdgeInsets.all(16),child:Wrap(spacing:8,runSpacing:8,children:[
        FilledButton.icon(onPressed:_canOperate?()=>_newOperation('handover'):null,icon:const Icon(Icons.assignment_turned_in),label:const Text('تسليم عهدة')),
        OutlinedButton.icon(onPressed:_canOperate?()=>_newOperation('return'):null,icon:const Icon(Icons.assignment_return),label:const Text('إرجاع أجهزة')),
        OutlinedButton.icon(onPressed:_canOperate?()=>_newOperation('transfer'):null,icon:const Icon(Icons.swap_horiz),label:const Text('نقل عهدة')),
        OutlinedButton.icon(onPressed:_canOperate?_replace:null,icon:const Icon(Icons.autorenew),label:const Text('استبدال جهاز')),
        OutlinedButton.icon(onPressed:_canOperate?_manageAccessories:null,icon:const Icon(Icons.devices_other),label:const Text('ملحقات الأجهزة')),
      ])),
      const Divider(height:1),
      Expanded(child:_documents.isEmpty?const Center(child:Text('لا توجد محاضر عهدة بعد. ابدأ بإنشاء محضر تسليم.')):ListView.separated(itemCount:_documents.length,separatorBuilder:(_,__)=>const Divider(height:1),itemBuilder:(ctx,i){
        final d=_documents[i];
        return ListTile(leading:const CircleAvatar(child:Icon(Icons.description_outlined)),title:Text(d['document_number'].toString()+' — '+_type(d['document_type']?.toString())),subtitle:Text((d['employee_from']??'—').toString()+' ← '+(d['employee_to']??'—').toString()+' • '+d['document_date'].toString()),trailing:IconButton(tooltip:'عرض المحضر وتصديره',onPressed:()=>_viewDocument(d),icon:const Icon(Icons.visibility_outlined)));
      })),
    ]),
  ));
}
