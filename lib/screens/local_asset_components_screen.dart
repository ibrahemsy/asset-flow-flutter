import 'package:flutter/material.dart';
import '../utils/field_hints.dart';
import '../services/asset_flow_api_client.dart';
import '../services/asset_flow_sync_service.dart';
import '../services/local_auth_service.dart';
import '../services/local_asset_component_service.dart';
import '../services/local_repository.dart';
import '../services/local_field_catalog_service.dart';
import '../utils/field_catalog_options.dart';
import '../widgets/catalog_autocomplete_field.dart';

class LocalAssetComponentsScreen extends StatefulWidget {
  const LocalAssetComponentsScreen({super.key, required this.user, this.centralApi});
  final LocalUser user;
  final AssetFlowApiClient? centralApi;
  @override
  State<LocalAssetComponentsScreen> createState() => _LocalAssetComponentsScreenState();
}

class _LocalAssetComponentsScreenState extends State<LocalAssetComponentsScreen> {
  final service = LocalAssetComponentService();
  final repo = LocalRepository();
  List<Map<String,Object?>> devices = [], parts = [];
  String? deviceId;
  bool loading = true;
  bool get canWrite => widget.user.role == 'director' || widget.user.role == 'technician';
  @override void initState() { super.initState(); load(); }
  Future<void> load() async {
    setState(() => loading = true);
    try {
      devices = await repo.all('devices', actorId: widget.user.id, actorUsername: widget.user.username);
      if (deviceId == null && devices.isNotEmpty) deviceId = devices.first['id'].toString();
      if (widget.centralApi != null) {
        final summary = await AssetFlowSyncService().synchronize(widget.centralApi!);
        if (summary.hasFailures && mounted) {
          message('بعض عناصر المزامنة لم تكتمل: ${summary.failures.take(3).join(' | ')}');
        }
      }
      parts = await service.components(deviceId: deviceId, actorId: widget.user.id, actorUsername: widget.user.username);
    } catch (e) { message('تعذر التحميل: $e'); }
    if (mounted) setState(() => loading = false);
  }
  void message(String s) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s))); }
  Future<void> registerPart() async {
    final number=TextEditingController(text:'CMP-${DateTime.now().toUtc().microsecondsSinceEpoch}'), name=TextEditingController(), manufacturer=TextEditingController(), model=TextEditingController(), partNumber=TextEditingController(), serial=TextEditingController(), reason=TextEditingController(text:'تسجيل قطعة');
    String type=LocalAssetComponentService.componentTypes.first;
    final typeController=TextEditingController(text:type);
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:const Text('تسجيل مكوّن داخلي'),content:SizedBox(width:440,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        CatalogAutocompleteField(
          controller:typeController,
          catalogKey:'component_types',
          suggestions:AssetFlowFieldOptions.componentTypes,
          decoration:InputDecoration(labelText:'نوع المكوّن',hintText:'اختر نوع المكوّن أو اكتب نوعاً جديداً',border:const OutlineInputBorder()),
          onChanged:(v)=>setLocal(()=>type=v),
        ),
        const SizedBox(height:8),
        TextField(controller:number,readOnly:true,decoration:InputDecoration(labelText:'المعرّف الداخلي للمكوّن (تلقائي)',hintText:'ينشئه النظام لتمييز المكوّن داخل قاعدة البيانات',border:const OutlineInputBorder())),
        const SizedBox(height:8),
        TextField(controller:name,decoration:InputDecoration(labelText:'اسم القطعة',hintText:assetFlowFieldHint('اسم القطعة'),border:const OutlineInputBorder())),
        const SizedBox(height:8),
        CatalogAutocompleteField(
          controller:manufacturer,
          catalogKey:'manufacturers',
          suggestions:AssetFlowFieldOptions.manufacturers,
          decoration:InputDecoration(labelText:'الشركة المصنعة',hintText:assetFlowFieldHint('الشركة المصنعة'),border:const OutlineInputBorder()),
          onChanged:(_)=>setLocal((){}),
        ),
        const SizedBox(height:8),
        CatalogAutocompleteField(
          controller:model,
          catalogKey:AssetFlowFieldOptions.catalogKeyForField('component_model',componentType:type,manufacturer:manufacturer.text),
          suggestions:AssetFlowFieldOptions.suggestionsForField('component_model',componentType:type,manufacturer:manufacturer.text),
          decoration:InputDecoration(labelText:'الموديل / الطراز',hintText:'مثال: Samsung 990 PRO أو Intel Core i7؛ اكتب الطراز الكامل إن توفر',border:const OutlineInputBorder()),
        ),
        const SizedBox(height:8),
        CatalogAutocompleteField(
          controller:partNumber,
          catalogKey:AssetFlowFieldOptions.catalogKeyForField('part_number',componentType:type,manufacturer:manufacturer.text),
          suggestions:const <String>[],
          decoration:InputDecoration(labelText:'رقم موديل القطعة لدى الشركة المصنعة',hintText:'أدخل رقم القطعة أو الرمز المصنعي على ملصقها أو عبوتها، إن توفر',border:const OutlineInputBorder()),
        ),
        const SizedBox(height:8),
                TextField(controller:serial,decoration:InputDecoration(labelText:'الرقم التسلسلي للقطعة',hintText:assetFlowFieldHint('الرقم التسلسلي'),border:const OutlineInputBorder())),
        const SizedBox(height:8),
        TextField(controller:reason,decoration:InputDecoration(labelText:'سبب التسجيل',hintText:assetFlowFieldHint('سبب التسجيل'),border:const OutlineInputBorder())),
      ]))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>typeController.text.trim().isEmpty||name.text.trim().isEmpty||reason.text.trim().isEmpty?null:Navigator.pop(ctx,true),child:const Text('حفظ'))])));
    if(ok==true && deviceId!=null) {
      try {
        final id = DateTime.now().microsecondsSinceEpoch.toString();
        final api = widget.centralApi;
        if (api != null) {
          await api.registerDeviceComponent(
            id: id,
            deviceId: deviceId!,
            componentType: type,
            name: name.text.trim(),
            componentNumber: number.text.trim(),
            partNumber: partNumber.text.trim().isEmpty ? null : partNumber.text.trim(),
            manufacturer: manufacturer.text.trim().isEmpty ? null : manufacturer.text.trim(),
            model: model.text.trim().isEmpty ? null : model.text.trim(),
            serialNumber: serial.text.trim().isEmpty ? null : serial.text.trim(),
            initialStatus: 'in_stock',
            reason: reason.text.trim(),
          );
          await AssetFlowSyncService().synchronize(api);
        } else {
          await service.register(id:id,number:number.text,deviceId:deviceId!,componentType:type,name:name.text,manufacturer:manufacturer.text,model:model.text,partNumber:partNumber.text,serialNumber:serial.text,actorId:widget.user.id,actorUsername:widget.user.username,reason:reason.text);
        }
        await LocalFieldCatalogService().rememberAll({
          'component_types':type,
          'manufacturers':manufacturer.text,
          AssetFlowFieldOptions.catalogKeyForField('component_model',componentType:type,manufacturer:manufacturer.text):model.text,
          AssetFlowFieldOptions.catalogKeyForField('part_number',componentType:type,manufacturer:manufacturer.text):partNumber.text,
        });
        await load();
      } catch(e) { message('فشل التسجيل: $e'); }
    }
    for(final x in [number,name,manufacturer,model,partNumber,serial,reason,typeController]) { x.dispose(); }
  }
  Future<void> act(Map<String,Object?> p,String action) async {
    if(action=='replace') { await replacePart(p); return; }
    final reason=TextEditingController();
    String condition='سليم';
    final ok=await showDialog<bool>(
      context:context,
      builder:(ctx)=>StatefulBuilder(
        builder:(ctx,setLocal)=>AlertDialog(
          title:Text(action=='install'?'تركيب القطعة':action=='remove'?'فك القطعة':'استبدال القطعة'),
          content:Column(
            mainAxisSize:MainAxisSize.min,
            children:[
              Text(p['name'].toString()),
              if(action!='install')
                DropdownButtonFormField<String>(
                  value:condition,
                  decoration:const InputDecoration(
                    labelText:'حالة القطعة',
                    border:OutlineInputBorder(),
                  ),
                  items:const ['سليم','يحتاج فحص','متضرر','تالف']
                      .map((v)=>DropdownMenuItem(value:v,child:Text(v)))
                      .toList(),
                  onChanged:(v)=>setLocal(()=>condition=v??condition),
                ),
              TextField(
                controller:reason,
                decoration:InputDecoration(
                  labelText:'سبب العملية',
                  hintText:assetFlowFieldHint('سبب العملية'),
                  border:const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions:[
            TextButton(
              onPressed:()=>Navigator.pop(ctx,false),
              child:const Text('إلغاء'),
            ),
            FilledButton(
              onPressed:()=>reason.text.trim().isEmpty?null:Navigator.pop(ctx,true),
              child:const Text('تنفيذ'),
            ),
          ],
        ),
      ),
    );
    if(ok==true) {
      try {
        final api = widget.centralApi;
        if (api != null) {
          await api.componentAction(
            p['id'].toString(),
            action: action,
            deviceId: action == 'install' ? deviceId : null,
            reason: reason.text.trim(),
            condition: condition,
          );
          await AssetFlowSyncService().synchronize(api);
        } else if(action=='install') {
          await service.install(
            componentId:p['id'].toString(),
            actorId:widget.user.id,
            actorUsername:widget.user.username,
            reason:reason.text,
          );
        } else {
          await service.remove(
            componentId:p['id'].toString(),
            actorId:widget.user.id,
            actorUsername:widget.user.username,
            reason:reason.text,
            condition:condition,
          );
        }
        await load();
      } catch(e) {
        message('فشلت العملية: $e');
      }
    }
    reason.dispose();
  }

  Future<void> replacePart(Map<String,Object?> oldPart) async {
    final candidates=parts.where((p)=>p['id']!=oldPart['id'] && p['component_type']==oldPart['component_type'] && (p['status']=='in_stock'||p['status']=='removed')).toList();
    if(candidates.isEmpty){message('لا توجد قطعة بديلة متاحة من النوع نفسه على هذا الأصل. سجّل القطعة البديلة أولاً.');return;}
    String? replacementId;
    final reason=TextEditingController();
    String condition='سليم';
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:const Text('استبدال مكوّن داخلي'),
      content:SizedBox(width:460,child:Column(mainAxisSize:MainAxisSize.min,children:[
        ListTile(title:Text('القطعة الحالية: ${oldPart['name']}'),subtitle:Text('رقمها: ${oldPart['component_number']}')),
        DropdownButtonFormField<String>(value:replacementId,isExpanded:true,decoration:InputDecoration(labelText: 'القطعة البديلة', hintText: assetFlowFieldHint('القطعة البديلة'),border:OutlineInputBorder()),items:candidates.map((p)=>DropdownMenuItem(value:p['id'].toString(),child:Text('${p['name']} — ${p['component_number']}'))).toList(),onChanged:(v)=>setLocal(()=>replacementId=v)),
        DropdownButtonFormField<String>(value:condition,decoration:InputDecoration(labelText: 'حالة القطعة القديمة', hintText: assetFlowFieldHint('حالة القطعة القديمة'),border:OutlineInputBorder()),items:const ['سليم','يحتاج فحص','متضرر','تالف'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>setLocal(()=>condition=v??condition)),
        TextField(controller:reason,decoration:InputDecoration(labelText: 'سبب الاستبدال', hintText: assetFlowFieldHint('سبب الاستبدال'),border:OutlineInputBorder())),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>replacementId==null||reason.text.trim().isEmpty?null:Navigator.pop(ctx,true),child:const Text('تنفيذ الاستبدال'))],
    )));
    if(ok==true){
      try{
        final api = widget.centralApi;
        if (api != null) {
          await api.componentAction(
            oldPart['id'].toString(),
            action: 'replace',
            replacementComponentId: replacementId,
            reason: reason.text.trim(),
            condition: condition,
          );
          await AssetFlowSyncService().synchronize(api);
        } else {
          await service.replace(oldComponentId:oldPart['id'].toString(),newComponentId:replacementId!,actorId:widget.user.id,actorUsername:widget.user.username,reason:reason.text.trim(),oldCondition:condition);
        }
        await load();
        message('تم استبدال المكوّن وتسجيل القطعتين في سجل الحركة.');
      }catch(e){message('فشل الاستبدال: $e');}
    }
    reason.dispose();
  }

  Future<void> history(Map<String,Object?> p) async {
    final api = widget.centralApi;
    final rows = api != null
        ? await api.componentHistory(p['id'].toString())
        : await service.history(p['id'].toString(), actorId: widget.user.id, actorUsername: widget.user.username);
    if(!mounted)return;
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text('سجل المكوّن: ${p['name']}'),content:SizedBox(width:500,child:ListView(shrinkWrap:true,children:rows.map((r)=>ListTile(title:Text('${r['movement_type']} — ${r['movement_number']}'),subtitle:Text('${r['created_at']} • ${r['reason']}'))).toList())),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق'))]));
  }
  @override Widget build(BuildContext context) => Directionality(textDirection:TextDirection.rtl,child:Padding(padding:const EdgeInsets.all(16),child:Column(children:[
    Row(children:[Expanded(child:DropdownButtonFormField<String>(value:deviceId,isExpanded:true,decoration:InputDecoration(labelText: 'الأصل / الجهاز', hintText: assetFlowFieldHint('الأصل / الجهاز'),border:OutlineInputBorder()),items:devices.map((d)=>DropdownMenuItem(value:d['id'].toString(),child:Text('${d['name']} — ${d['asset_number']??'—'}'))).toList(),onChanged:(v)async{setState(()=>deviceId=v);await load();})),IconButton(onPressed:load,icon:const Icon(Icons.refresh))]),
    const SizedBox(height:12),Row(children:[Expanded(child:Text('المكونات الداخلية (${parts.length})',style:Theme.of(context).textTheme.titleMedium)),if(canWrite)FilledButton.icon(onPressed:registerPart,icon:const Icon(Icons.add),label:const Text('إضافة مكوّن'))]),
    Expanded(child:loading?const Center(child:CircularProgressIndicator()):ListView(children:parts.map((p){final status=p['status'].toString();return ListTile(title:Text('${p['name']} — ${p['component_type']}'),subtitle:Text('المعرّف الداخلي: ${p['component_number']} • الشركة المصنعة: ${p['manufacturer']??'—'} • الموديل / الطراز: ${p['model']??'—'} • رقم موديل القطعة: ${p['part_number']??'—'} • الرقم التسلسلي: ${p['serial_number']??'—'} • الحالة: $status'),trailing:PopupMenuButton<String>(onSelected:(v){if(v=='history')history(p);if(v=='install')act(p,'install');if(v=='remove')act(p,'remove');if(v=='replace')act(p,'replace');},itemBuilder:(_)=>[const PopupMenuItem(value:'history',child:Text('سجل الحركة')),if(canWrite&&status!='installed')const PopupMenuItem(value:'install',child:Text('تركيب')),if(canWrite&&status=='installed')const PopupMenuItem(value:'remove',child:Text('فك')),if(canWrite&&status=='installed')const PopupMenuItem(value:'replace',child:Text('استبدال بقطعة أخرى'))]));}).toList()))
  ])));
}
