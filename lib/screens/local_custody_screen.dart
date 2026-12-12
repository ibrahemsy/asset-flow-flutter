import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../services/local_custody_service.dart';
import '../services/local_auth_service.dart';

class LocalCustodyScreen extends StatefulWidget {
  const LocalCustodyScreen({super.key,required this.user});
  final LocalUser user;
  @override
  State<LocalCustodyScreen> createState()=>_LocalCustodyScreenState();
}
class _LocalCustodyScreenState extends State<LocalCustodyScreen> {
  final _service=LocalCustodyService();
  List<Map<String,Object?>> _documents=[];
  bool _loading=true;
  bool get _canOperate=>widget.user.isAdministrator||widget.user.role=='technician';
  @override
  void initState(){super.initState();_reload();}
  Future<void> _reload() async {
    setState(()=>_loading=true);
    try{final rows=await _service.documents();if(mounted)setState(()=>_documents=rows);}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  void _message(String value){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));}
  String _type(String? type)=>switch(type){'handover'=>'تسليم عهدة','return'=>'إرجاع عهدة','transfer'=>'نقل عهدة','replacement'=>'استبدال جهاز',_=>'عملية عهدة'};

  Future<void> _newOperation(String type) async {
    final all=await _service.devices();
    final from=TextEditingController(),to=TextEditingController(),accessories=TextEditingController(),notes=TextEditingController();
    final selected=<String>{};var condition='سليم';
    final options=type=='handover'?all.where((d)=>(d['assigned_employee']?.toString().trim().isEmpty??true)&&(d['status']=='متاح')).toList():all;
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:Text(_type(type)),
      content:SizedBox(width:590,height:550,child:Column(children:[
        if(type=='return'||type=='transfer')Padding(padding:const EdgeInsets.only(bottom:10),child:TextField(controller:from,onChanged:(_)=>setLocal(()=>{}),decoration:const InputDecoration(labelText:'اسم الموظف الحالي',border:OutlineInputBorder()))),
        if(type=='handover'||type=='transfer')Padding(padding:const EdgeInsets.only(bottom:10),child:TextField(controller:to,decoration:const InputDecoration(labelText:'اسم الموظف المستلم',border:OutlineInputBorder()))),
        if(type=='handover'||type=='return')Padding(padding:const EdgeInsets.only(bottom:10),child:TextField(controller:accessories,decoration:InputDecoration(labelText:type=='handover'?'الملحقات المسلّمة':'الملحقات المُعادة',border:const OutlineInputBorder()))),
        if(type=='return')Padding(padding:const EdgeInsets.only(bottom:10),child:DropdownButtonFormField<String>(value:condition,decoration:const InputDecoration(labelText:'حالة الجهاز عند الإرجاع',border:OutlineInputBorder()),items:['سليم','يحتاج فحص','متضرر'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>setLocal(()=>condition=v??'سليم'))),
        Align(alignment:Alignment.centerRight,child:Text('الأجهزة المختارة: '+selected.length.toString())),
        Expanded(child:options.isEmpty?const Center(child:Text('لا توجد أجهزة متاحة.')):ListView.builder(itemCount:options.length,itemBuilder:(_,i){
          final d=options[i],id=d['id'].toString(),assigned=d['assigned_employee']?.toString()??'';
          final eligible=type=='handover'||(assigned.trim().isNotEmpty&&((type!='return'&&type!='transfer')||from.text.trim().isEmpty||assigned==from.text.trim()));
          return CheckboxListTile(value:selected.contains(id),onChanged:eligible?(v)=>setLocal(()=>v==true?selected.add(id):selected.remove(id)):null,
            title:Text(d['name']?.toString()??'جهاز'),
            subtitle:Text((d['asset_number']??'بلا رقم').toString()+' • '+(assigned.isEmpty?'متاح':'بعهدة '+assigned)),dense:true);
        })),
        TextField(controller:notes,maxLines:2,decoration:const InputDecoration(labelText:'ملاحظات المحضر',border:OutlineInputBorder())),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:(){
        if(selected.isEmpty){ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content:Text('اختر جهازاً واحداً على الأقل.')));return;}
        if((type=='return'||type=='transfer')&&from.text.trim().isEmpty){ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content:Text('أدخل اسم الموظف الحالي.')));return;}
        if((type=='handover'||type=='transfer')&&to.text.trim().isEmpty){ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content:Text('أدخل اسم الموظف المستلم.')));return;}
        Navigator.pop(ctx,true);
      },child:const Text('إنشاء المحضر'))],
    )));
    if(ok==true){
      try{
        String number;
        if(type=='handover')number=await _service.handover(employee:to.text.trim(),deviceIds:selected.toList(),actorId:widget.user.id,actorUsername:widget.user.username,accessories:accessories.text.trim(),notes:notes.text.trim());
        else if(type=='return')number=await _service.returnDevices(employee:from.text.trim(),deviceIds:selected.toList(),actorId:widget.user.id,actorUsername:widget.user.username,condition:condition,accessories:accessories.text.trim(),notes:notes.text.trim());
        else number=await _service.transfer(fromEmployee:from.text.trim(),toEmployee:to.text.trim(),deviceIds:selected.toList(),actorId:widget.user.id,actorUsername:widget.user.username,condition:condition,notes:notes.text.trim());
        _message('تم تنفيذ العملية وإنشاء المحضر '+number);await _reload();
      }catch(e){_message('لم تتم العملية: '+e.toString());}
    }
    from.dispose();to.dispose();accessories.dispose();notes.dispose();
  }

  Future<void> _replace() async {
    final all=await _service.devices();
    final oldDevices=all.where((d)=>(d['assigned_employee']?.toString().trim().isNotEmpty??false)).toList();
    final newDevices=all.where((d)=>(d['assigned_employee']?.toString().trim().isEmpty??true)&&(d['status']=='متاح')).toList();
    String? oldId,newId;var condition='سليم';final notes=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:const Text('استبدال جهاز بعهدة موظف'),
      content:SizedBox(width:480,child:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(value:oldId,decoration:const InputDecoration(labelText:'الجهاز القديم',border:OutlineInputBorder()),items:oldDevices.map((d)=>DropdownMenuItem(value:d['id'].toString(),child:Text(d['name'].toString()+' — '+d['assigned_employee'].toString()))).toList(),onChanged:(v)=>setLocal(()=>oldId=v)),
        const SizedBox(height:12),
        DropdownButtonFormField<String>(value:newId,decoration:const InputDecoration(labelText:'الجهاز البديل المتاح',border:OutlineInputBorder()),items:newDevices.map((d)=>DropdownMenuItem(value:d['id'].toString(),child:Text(d['name'].toString()+' — '+(d['asset_number']??'').toString()))).toList(),onChanged:(v)=>setLocal(()=>newId=v)),
        const SizedBox(height:12),DropdownButtonFormField<String>(value:condition,decoration:const InputDecoration(labelText:'حالة الجهاز القديم عند الاستبدال',border:OutlineInputBorder()),items:['سليم','يحتاج فحص','متضرر'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>setLocal(()=>condition=v??'سليم')),
        const SizedBox(height:12),TextField(controller:notes,decoration:const InputDecoration(labelText:'ملاحظات',border:OutlineInputBorder())),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:oldId!=null&&newId!=null?()=>Navigator.pop(ctx,true):null,child:const Text('تنفيذ الاستبدال'))],
    )));
    if(ok==true){
      try{
        final old=oldDevices.firstWhere((d)=>d['id']==oldId);
        final number=await _service.replaceDevice(employee:old['assigned_employee'].toString(),oldDeviceId:oldId!,newDeviceId:newId!,actorId:widget.user.id,actorUsername:widget.user.username,notes:notes.text.trim());
        _message('تم الاستبدال وإنشاء المحضر '+number);await _reload();
      }catch(e){_message('تعذر الاستبدال: '+e.toString());}
    }
    notes.dispose();
  }

  Future<void> _viewDocument(Map<String,Object?> doc) async {
    final rows=await _service.documentItems(doc['id'].toString());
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
    b..writeln('ملاحظات: '+(doc['notes']??'—').toString())..writeln('')..writeln('توقيع المسلم: ____________________')..writeln('توقيع المستلم: ____________________')..writeln('توقيع المسؤول: ____________________');
    if(!mounted)return;
    showDialog(context:context,builder:(ctx)=>AlertDialog(title:Text('محضر '+doc['document_number'].toString()),content:SizedBox(width:620,child:SingleChildScrollView(child:SelectableText(b.toString(),textDirection:TextDirection.rtl))),actions:[
      TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق')),
      FilledButton.icon(onPressed:()=>_exportPrintable(doc,rows),icon:const Icon(Icons.print),label:const Text('حفظ نسخة للطباعة')),
    ]));
  }

  Future<void> _exportPrintable(Map<String,Object?> doc,List<Map<String,Object?>> rows) async {
    String e(Object? v)=>const HtmlEscape().convert(v?.toString()??'—');
    final body=rows.map((r)=>'<tr><td>'+e(r['device_name'])+'</td><td>'+e(r['asset_number'])+'</td><td>'+e(r['serial_number'])+'</td><td>'+e(r['action'])+'</td><td>'+e(r['condition'])+'</td><td>'+e(r['accessories'])+'</td></tr>').join();
    final html='<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><title>'+e(doc['document_number'])+'</title><style>body{font-family:Tahoma,Arial;margin:32px;color:#111}h1,h2{text-align:center}table{width:100%;border-collapse:collapse;margin:22px 0}td,th{border:1px solid #555;padding:8px;text-align:right}th{background:#eee}.sign{display:flex;justify-content:space-between;margin-top:70px}@media print{button{display:none}body{margin:12mm}}</style><body><button onclick="window.print()">طباعة</button><h2>وزارة الطوارئ وإدارة الكوارث</h2><h3 style="text-align:center">المركز الوطني للأرصاد الجوية — دائرة الاتصالات وتقانة المعلومات</h3><h1>محضر '+e(_type(doc['document_type']?.toString()))+'</h1><p><b>رقم المحضر:</b> '+e(doc['document_number'])+'</p><p><b>التاريخ:</b> '+e(doc['document_date'])+'</p><p><b>الموظف المسلم منه:</b> '+e(doc['employee_from'])+' &nbsp; <b>المستلم:</b> '+e(doc['employee_to'])+'</p><p><b>المسؤول المنفذ:</b> '+e(doc['issued_by'])+'</p><table><thead><tr><th>الجهاز</th><th>رقم الأصل</th><th>الرقم التسلسلي</th><th>الإجراء</th><th>الحالة</th><th>الملحقات</th></tr></thead><tbody>'+body+'</tbody></table><p><b>ملاحظات:</b> '+e(doc['notes'])+'</p><div class="sign"><div>توقيع المسلم: ____________</div><div>توقيع المستلم: ____________</div><div>توقيع المسؤول: ____________</div></div><p>حقوق النشر © 2026 إبراهيم زينب</p></body></html>';
    final path=await FilePicker.saveFile(dialogTitle:'حفظ محضر العهدة للطباعة',fileName:doc['document_number'].toString()+'.html',type:FileType.custom,allowedExtensions:['html']);
    if(path==null)return;
    await File(path).writeAsString(html,flush:true);
    _message('تم حفظ المحضر. افتح ملف HTML ثم اختر طباعة أو Ctrl+P.');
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
      ])),
      const Divider(height:1),
      Expanded(child:_documents.isEmpty?const Center(child:Text('لا توجد محاضر عهدة بعد. ابدأ بإنشاء محضر تسليم.')):ListView.separated(itemCount:_documents.length,separatorBuilder:(_,__)=>const Divider(height:1),itemBuilder:(ctx,i){
        final d=_documents[i];
        return ListTile(leading:const CircleAvatar(child:Icon(Icons.description_outlined)),title:Text(d['document_number'].toString()+' — '+_type(d['document_type']?.toString())),subtitle:Text((d['employee_from']??'—').toString()+' ← '+(d['employee_to']??'—').toString()+' • '+d['document_date'].toString()),trailing:IconButton(tooltip:'عرض المحضر وتصديره',onPressed:()=>_viewDocument(d),icon:const Icon(Icons.visibility_outlined)));
      })),
    ]),
  ));
}
