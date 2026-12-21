import 'package:flutter/material.dart';
import '../utils/field_hints.dart';
import '../services/local_auth_service.dart';
import '../services/local_network_service.dart';

class LocalNetworkPortsScreen extends StatefulWidget {
  const LocalNetworkPortsScreen({super.key,required this.user});
  final LocalUser user;
  @override
  State<LocalNetworkPortsScreen> createState()=>_LocalNetworkPortsScreenState();
}
class _LocalNetworkPortsScreenState extends State<LocalNetworkPortsScreen>{
  final _service=LocalNetworkService();
  List<Map<String,Object?>> _switches=[],_devices=[],_rows=[];
  String? _switchId,_deviceId;
  final _port=TextEditingController();
  bool _loading=true,_saving=false;
  bool get _canOperate => widget.user.isAdministrator || widget.user.role == 'technician';
  @override
  void initState(){super.initState();_load();}
  @override
  void dispose(){_port.dispose();super.dispose();}
  Future<void> _load()async{
    setState(()=>_loading=true);
    try{
      final values=await Future.wait([_service.switches(actorId:widget.user.id,username:widget.user.username),_service.unassignedDevices(actorId:widget.user.id,username:widget.user.username),_service.assignments(actorId:widget.user.id,username:widget.user.username)]);
      if(!mounted)return;
      setState((){
        _switches=values[0];_devices=values[1];_rows=values[2];
        _switchId=_switches.any((s)=>s['id']==_switchId)?_switchId:(_switches.isEmpty?null:_switches.first['id'] as String);
        _deviceId=_devices.any((d)=>d['id']==_deviceId)?_deviceId:(_devices.isEmpty?null:_devices.first['id'] as String);
      });
    }catch(e){_message('تعذر تحميل المنافذ: '+e.toString());}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  void _message(String value){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));}
  Future<void> _assign()async{
    if(!_canOperate){_message('صلاحية المشاهدة لا تسمح بتعديل توصيلات الشبكة.');return;}
    final number=int.tryParse(_port.text.trim());
    if(_switchId==null||_deviceId==null||number==null){_message('اختر السويتش والجهاز وأدخل رقم منفذ صحيحاً.');return;}
    setState(()=>_saving=true);
    try{
      await _service.assignDevice(switchId:_switchId!,portNumber:number,deviceId:_deviceId!,actorId:widget.user.id,username:widget.user.username);
      _port.clear();_message('تم ربط الجهاز بالمنفذ بنجاح.');await _load();
    }catch(e){_message('لم يتم الربط: '+e.toString());}
    finally{if(mounted)setState(()=>_saving=false);}
  }
  Future<void> _initializePorts() async {
    if (!_canOperate) { _message('هذه العملية تتطلب صلاحية مدير أو فني.'); return; }
    if (_switchId == null) return;
    setState(() => _saving = true);
    try {
      final created = await _service.ensurePortsForSwitch(
        switchId: _switchId!,
        actorId: widget.user.id,
        username: widget.user.username,
      );
      await _load();
      _message(created == 0
          ? 'منافذ السويتش مسجلة مسبقاً.'
          : 'تم إنشاء $created منفذاً فارغاً في سجل السويتش.');
    } catch (e) {
      _message('تعذر إنشاء سجل المنافذ: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
  Future<void> _remove(Map<String,Object?> row)async{
    if(!_canOperate){_message('صلاحية المشاهدة لا تسمح بإلغاء ربط المنافذ.');return;}
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('إلغاء ربط المنفذ'),content:Text('هل تريد إلغاء ربط '+row['device_name'].toString()+' من المنفذ '+row['port_number'].toString()+'؟'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأكيد'))],
    ));
    if(yes!=true)return;
    try{await _service.unassign(row['id'].toString(),actorId:widget.user.id,username:widget.user.username);await _load();_message('تم إلغاء الربط.');}
    catch(e){_message('تعذر إلغاء الربط: '+e.toString());}
  }
  @override
  Widget build(BuildContext context)=>Padding(
    padding:const EdgeInsets.all(20),
    child:_loading?const Center(child:CircularProgressIndicator()):Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text('ربط الأجهزة بمنافذ السويتشات',style:Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height:6),
      const Text('يمكن تسجيل الجهاز أولاً ضمن الأصول، ثم تعيين السويتش والمنفذ لاحقاً. يمنع النظام تكرار المنفذ أو ربط الجهاز بأكثر من منفذ.'),
      const SizedBox(height:18),
      if(!_canOperate) const Card(child:Padding(padding:EdgeInsets.all(12),child:Text('وضع المشاهدة: يمكنك استعراض توصيلات السويتشات دون إنشاء منافذ أو ربط الأجهزة أو إلغاء الربط.'))),
      if(_canOperate) Card(child:Padding(padding:const EdgeInsets.all(16),child:Wrap(spacing:12,runSpacing:12,crossAxisAlignment:WrapCrossAlignment.end,children:[
        SizedBox(width:220,child:DropdownButtonFormField<String>(value:_switchId,decoration:InputDecoration(labelText: 'السويتش', hintText: assetFlowFieldHint('السويتش'),border:OutlineInputBorder()),items:_switches.map((s)=>DropdownMenuItem(value:s['id'] as String,child:Text(s['switch_number'].toString()+' — '+s['name'].toString()))).toList(),onChanged:(v)=>setState(()=>_switchId=v))),
        SizedBox(width:220,child:DropdownButtonFormField<String>(value:_deviceId,decoration:InputDecoration(labelText: 'الجهاز غير المرتبط', hintText: assetFlowFieldHint('الجهاز غير المرتبط'),border:OutlineInputBorder()),items:_devices.map((d)=>DropdownMenuItem(value:d['id'] as String,child:Text(d['name'].toString()+' '+(d['asset_number']??'').toString()))).toList(),onChanged:(v)=>setState(()=>_deviceId=v))),
        SizedBox(width:130,child:TextField(controller:_port,keyboardType:TextInputType.number,decoration:InputDecoration(labelText: 'رقم المنفذ', hintText: assetFlowFieldHint('رقم المنفذ'),border:OutlineInputBorder()))),
        FilledButton.icon(onPressed:_saving||_switches.isEmpty||_devices.isEmpty?null:_assign,icon:const Icon(Icons.link),label:Text(_saving?'جارٍ الحفظ':'ربط الجهاز')),
        OutlinedButton.icon(onPressed:_saving||_switchId==null?null:_initializePorts,icon:const Icon(Icons.playlist_add),label:const Text('إنشاء سجل منافذ السويتش')),
      ]))),
      const SizedBox(height:16),
      Text('سجل المنافذ والتوصيلات ('+_rows.length.toString()+')',style:Theme.of(context).textTheme.titleLarge),
      const SizedBox(height:8),
      Expanded(child:_rows.isEmpty?const Center(child:Text('لا توجد توصيلات مسجلة بعد.')):ListView.separated(itemCount:_rows.length,separatorBuilder:(_,__)=>const Divider(height:1),itemBuilder:(ctx,i){
        final r=_rows[i];
        return ListTile(leading:const CircleAvatar(child:Icon(Icons.settings_ethernet)),title:Text(r['switch_number'].toString()+' — منفذ '+r['port_number'].toString()),subtitle:Text((r['device_name']??'منفذ فارغ — لم يخصص لجهاز').toString()+' '+(r['asset_number']??'').toString()),trailing:r['device_id']==null||!_canOperate?null:IconButton(tooltip:'إلغاء ربط الجهاز مع إبقاء المنفذ',onPressed:()=>_remove(r),icon:const Icon(Icons.link_off)));
      })),
    ]),
  );
}
