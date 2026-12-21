import 'dart:convert';
import 'package:flutter/material.dart';
import '../utils/field_hints.dart';
import '../services/local_auth_service.dart';
import '../services/local_network_service.dart';
import '../services/local_repository.dart';
import '../services/local_network_infrastructure_service.dart';
import '../utils/network_topology.dart';

/// Offline topology view derived only from local SQLite network records.
class LocalNetworkMapScreen extends StatefulWidget {
  const LocalNetworkMapScreen({super.key,required this.user});
  final LocalUser user;
  @override
  State<LocalNetworkMapScreen> createState()=>_LocalNetworkMapScreenState();
}
class _LocalNetworkMapScreenState extends State<LocalNetworkMapScreen>{
  final _repo=LocalRepository();
  final _service=LocalNetworkService();
  final _infrastructure=LocalNetworkInfrastructureService();
  List<Map<String,Object?>> _networks=[],_switches=[],_assignments=[],_connections=[];
  bool _loading=true;
  bool get _canEdit=>widget.user.isAdministrator||widget.user.role=='technician';
  @override
  void initState(){super.initState();_load();}
  void _message(String value){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));}
  Future<void> _load()async{
    if(mounted)setState(()=>_loading=true);
    try{
      final v=await Future.wait([
        _repo.all('telecom_networks', actorId: widget.user.id, actorUsername: widget.user.username),
        _service.switches(actorId:widget.user.id,username:widget.user.username),
        _service.assignments(actorId:widget.user.id,username:widget.user.username),
        _infrastructure.cables(actorId:widget.user.id,username:widget.user.username),
        _infrastructure.cableRoutes(actorId:widget.user.id,username:widget.user.username),
      ]);
      final routes=v[4];
      final routeSegmentLists=await Future.wait(routes.map((route)=>_infrastructure.cableRouteSegments(
        routeId:route['id'].toString(),
        actorId:widget.user.id,
        username:widget.user.username,
      )));
      final segmentsByRoute=<String,List<Map<String,Object?>>>{};
      for(var i=0;i<routes.length;i++){
        segmentsByRoute[routes[i]['id'].toString()]=routeSegmentLists[i];
      }
      final connections=buildNetworkTopologyConnections(
        cables:v[3],
        routes:routes,
        segmentsByRoute:segmentsByRoute,
      );
      if(mounted)setState((){
        _networks=v[0];
        _switches=v[1];
        _assignments=v[2];
        _connections=connections;
      });
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر إنشاء خريطة الشبكة: '+e.toString())));
    }finally{
      if(mounted)setState(()=>_loading=false);
    }
  }
  Map<String,dynamic> _meta(Map<String,Object?> row){
    try{final x=jsonDecode(row['data_json']?.toString()??'{}');return x is Map<String,dynamic>?x:Map<String,dynamic>.from(x as Map);}
    catch(_){return <String,dynamic>{};}
  }
  String _networkLabel(Map<String,Object?> n){
    final type=n['type']?.toString().trim()??'';
    if(RegExp(r'internal|داخلي',caseSensitive:false).hasMatch(type))return 'شبكة داخلية';
    if(RegExp(r'external|internet|إنترنت|خارجي',caseSensitive:false).hasMatch(type))return 'إنترنت خارجي';
    return type.isEmpty?'نوع اتصال غير محدد':type;
  }
  List<Map<String,Object?>> _forNetwork(String id)=>_switches.where((s)=>_meta(s)['network_id']==id).toList();
  List<Map<String,Object?>> _unlinked()=>_switches.where((s)=>!_networks.any((n)=>n['id']==_meta(s)['network_id'])).toList();
  List<Map<String,Object?>> _assigned(String id)=>_assignments.where((p)=>p['switch_id']==id&&p['device_id']!=null).toList();

  String _connectionStatusLabel(Object? status)=>switch(status?.toString()){
    'installed'=>'مركّب / نشط',
    'spare'=>'احتياطي',
    'faulty'=>'معطّل',
    'disconnected'=>'مفصول',
    'removed'=>'مزال من الخدمة',
    _=>'غير محدد',
  };

  IconData _endpointIcon(Object? type)=>switch(type?.toString()){
    'switch_port'=>Icons.settings_ethernet,
    'outlet_jack'||'outlet_back'=>Icons.meeting_room_outlined,
    'patch_panel_port'=>Icons.view_module_outlined,
    _=>Icons.devices_other,
  };

  Widget _endpointNode(String heading,String label,Object? type){
    final theme=Theme.of(context);
    return Container(
      constraints:const BoxConstraints(minHeight:76),
      padding:const EdgeInsets.all(12),
      decoration:BoxDecoration(
        color:theme.colorScheme.surfaceContainerHighest,
        borderRadius:BorderRadius.circular(12),
        border:Border.all(color:theme.colorScheme.outlineVariant),
      ),
      child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Icon(_endpointIcon(type),color:theme.colorScheme.primary,size:22),
        const SizedBox(width:8),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(heading,style:theme.textTheme.labelSmall?.copyWith(color:theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height:4),
          Text(label.isEmpty?'طرف غير محدد':label,style:theme.textTheme.bodyMedium?.copyWith(fontWeight:FontWeight.w600)),
        ])),
      ]),
    );
  }

  Widget _connectionCard(Map<String,Object?> connection){
    final routeName=connection['route_name']?.toString();
    final cableNumber=connection['cable_number']?.toString()??'وصلة بلا رقم';
    final length=connection['length_m'];
    final lengthLabel=length is num?'${length.toStringAsFixed(1)} م':'الطول غير محدد';
    final usage=connection['usage_type']?.toString().trim()??'';
    final cableType=connection['cable_type']?.toString().trim()??'';
    final status=connection['status'];
    final theme=Theme.of(context);
    return Card(
      margin:const EdgeInsets.only(bottom:10),
      child:Padding(
        padding:const EdgeInsets.all(14),
        child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Wrap(spacing:8,runSpacing:6,crossAxisAlignment:WrapCrossAlignment.center,children:[
            Text(cableNumber,style:theme.textTheme.titleSmall?.copyWith(fontWeight:FontWeight.bold)),
            Chip(
              visualDensity:VisualDensity.compact,
              label:Text(_connectionStatusLabel(status)),
            ),
            if(routeName!=null&&routeName.isNotEmpty)
              Chip(visualDensity:VisualDensity.compact,label:Text('المسار: $routeName')),
          ]),
          const SizedBox(height:10),
          Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
            Expanded(child:_endpointNode('الطرف الأول',connection['endpoint_a_label']?.toString()??'',connection['endpoint_a_type']??connection['from_type'])),
            Padding(
              padding:const EdgeInsets.symmetric(horizontal:8),
              child:Icon(Icons.cable,color:theme.colorScheme.primary,size:26),
            ),
            Expanded(child:_endpointNode('الطرف الثاني',connection['endpoint_b_label']?.toString()??'',connection['endpoint_b_type']??connection['to_type'])),
          ]),
          const SizedBox(height:8),
          Text([
            if(cableType.isNotEmpty)cableType,
            lengthLabel,
            if(usage.isNotEmpty)usage,
            if(connection['length_kind']=='actual')'طول فعلي',
            if(connection['length_kind']=='estimated')'طول تقديري',
          ].join(' • '),style:theme.textTheme.bodySmall),
        ]),
      ),
    );
  }

  Widget _topologyDiagram(NetworkTopologyGraph graph) {
    final layout = layoutNetworkTopologyGraph(graph);
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: CustomPaint(
          size: Size(layout.width, layout.height),
          painter: _NetworkTopologyPainter(
            graph: graph,
            layout: layout,
            colors: theme.colorScheme,
            textTheme: theme.textTheme,
          ),
        ),
      ),
    );
  }

  Widget _topologyLegend() {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 14,
      runSpacing: 8,
      children: [
        _legendItem('نشط / مركب', colors.primary),
        _legendItem('احتياطي', colors.tertiary),
        _legendItem('معطل', colors.error),
        _legendItem('مفصول / غير محدد', colors.outline),
      ],
    );
  }

  Widget _legendItem(String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );

  Widget _topologySection(){
    final graph = buildNetworkTopologyGraph(_connections);
    return Card(
      margin:const EdgeInsets.only(bottom:16),
      child:Padding(
        padding:const EdgeInsets.all(16),
        child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Row(children:[
            const Icon(Icons.account_tree_outlined,size:26),
            const SizedBox(width:10),
            Expanded(child:Text('خريطة التوصيلات الفعلية',style:Theme.of(context).textTheme.titleLarge)),
            Chip(label:Text('${graph.nodes.length} نقطة')),
            const SizedBox(width:6),
            Chip(label:Text('${graph.edges.length} وصلة')),
          ]),
          const SizedBox(height:4),
          const Text('يتم دمج كل نقطة فعلية مرة واحدة؛ لذلك تظهر منافذ السويتشات والمقابس المشتركة كعقد مترابطة، وتوضح الخطوط الكابلات ومقاطع المسارات المسجلة.'),
          const SizedBox(height:12),
          if(graph.nodes.isEmpty)
            const Padding(
              padding:EdgeInsets.symmetric(vertical:12),
              child:Text('لا توجد توصيلات موثقة بعد. أضف كابلاً أو مقطع مسار من قسم البنية التحتية للشبكة لتظهر العقد والروابط هنا.'),
            )
          else ...[
            _topologyDiagram(graph),
            const SizedBox(height:10),
            _topologyLegend(),
            const Divider(height:24),
            Text('تفاصيل الكابلات والمسارات',style:Theme.of(context).textTheme.titleMedium),
            const SizedBox(height:8),
            for(final connection in _connections)_connectionCard(connection),
          ],
        ]),
      ),
    );
  }

  Future<void> _editMetadata(Map<String,Object?> sw)async{
    if (!_canEdit) { _message('تعديل مواقع السويتشات يتطلب صلاحية مدير أو فني.'); return; }
    final meta=_meta(sw);
    String? networkId=_networks.any((n)=>n['id']==meta['network_id'])?meta['network_id']?.toString():null;
    final floor=TextEditingController(text:meta['floor']?.toString()??'');
    final number=TextEditingController(text:meta['network_number']?.toString()??'');
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:Text('معلومات موقع السويتش '+sw['switch_number'].toString()),
      content:SizedBox(width:430,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(
          initialValue:networkId,
          decoration:InputDecoration(labelText: 'شبكة الاتصال', hintText: assetFlowFieldHint('شبكة الاتصال'),border:OutlineInputBorder()),
          items:_networks.map((n)=>DropdownMenuItem(value:n['id'].toString(),child:Text(n['name'].toString()+' — '+_networkLabel(n)))).toList(),
          onChanged:(v)=>setLocal(()=>networkId=v),
        ),
        const SizedBox(height:12),
        TextField(controller:number,decoration:InputDecoration(labelText: 'رقم الشبكة / المعرّف', hintText: assetFlowFieldHint('رقم الشبكة / المعرّف'),border:OutlineInputBorder())),
        const SizedBox(height:12),
        TextField(controller:floor,decoration:InputDecoration(labelText: 'الطابق / الموقع', hintText: assetFlowFieldHint('الطابق / الموقع'),border:OutlineInputBorder())),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حفظ الموقع'))],
    )));
    if(ok==true){
      try{
        final updated={...meta,'network_id':networkId,'network_number':number.text.trim(),'floor':floor.text.trim()};
        await _repo.save('network_switches',id:sw['id'].toString(),actorId:widget.user.id,actorUsername:widget.user.username,values:{
          'switch_number':sw['switch_number'],'name':sw['name'],'ports_count':sw['ports_count'],'data_json':jsonEncode(updated),
        });
        await _load();
      }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر حفظ موقع السويتش: '+e.toString())));}
    }
    floor.dispose();number.dispose();
  }

  Future<void> _initializePorts(Map<String,Object?> sw) async {
    if (!_canEdit) { _message('إنشاء سجل المنافذ يتطلب صلاحية مدير أو فني.'); return; }
    try {
      final created = await _service.ensurePortsForSwitch(
        switchId: sw['id'].toString(),
        actorId: widget.user.id,
        username: widget.user.username,
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(created == 0
              ? 'سجل المنافذ موجود مسبقاً دون تغيير.'
              : 'تم إنشاء $created منفذاً في سجل السويتش.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر إنشاء سجل المنافذ: $e')),
        );
      }
    }
  }

  Future<void> _managePorts(Map<String,Object?> sw) async {
    if (!_canEdit) { _message('إدارة المنافذ تتطلب صلاحية مدير أو فني.'); return; }
    try {
      await _service.ensurePortsForSwitch(switchId: sw['id'].toString(), actorId: widget.user.id, username: widget.user.username);
      final devices = await _service.unassignedDevices(actorId:widget.user.id,username:widget.user.username);
      final ports = await _service.assignments(actorId:widget.user.id,username:widget.user.username);
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (dialogContext) {
        String? selectedDevice = devices.isEmpty ? null : devices.first['id']?.toString();
        final used = ports.where((p) => p['switch_id'] == sw['id'] && p['device_id'] != null).toList();
        final usedNumbers = used.map((p) => (p['port_number'] as num).toInt()).toSet();
        final maxPorts = (sw['ports_count'] as num?)?.toInt() ?? 0;
        final freeNumbers = List<int>.generate(maxPorts, (i) => i + 1).where((n) => !usedNumbers.contains(n)).toList();
        int? selectedPort = freeNumbers.isEmpty ? null : freeNumbers.first;
        return StatefulBuilder(builder: (ctx, setDialogState) => AlertDialog(
          title: Text('إدارة منافذ ${sw['switch_number']}'),
          content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('إسناد جهاز إلى منفذ شاغر', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: selectedDevice, isExpanded: true,
                decoration: InputDecoration(labelText: 'الجهاز غير المرتبط', hintText: assetFlowFieldHint('الجهاز غير المرتبط'), border: OutlineInputBorder()),
                items: devices.map((d) => DropdownMenuItem<String>(value: d['id'].toString(), child: Text('${d['name']} — ${d['asset_number'] ?? ''}', overflow: TextOverflow.ellipsis))).toList(),
                onChanged: (v) => setDialogState(() => selectedDevice = v),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                initialValue: selectedPort,
                decoration: InputDecoration(labelText: 'رقم المنفذ الشاغر', hintText: assetFlowFieldHint('رقم المنفذ الشاغر'), border: OutlineInputBorder()),
                items: freeNumbers.map((n) => DropdownMenuItem<int>(value: n, child: Text('منفذ $n'))).toList(),
                onChanged: (v) => setDialogState(() => selectedPort = v),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: selectedDevice == null || selectedPort == null ? null : () async {
                  try {
                    await _service.assignDevice(switchId: sw['id'].toString(), portNumber: selectedPort!, deviceId: selectedDevice!, actorId: widget.user.id, username: widget.user.username);
                    if (ctx.mounted) Navigator.pop(ctx);
                    await _load();
                  } catch (e) {
                    if (ctx.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إسناد الجهاز: $e')));
                  }
                },
                icon: const Icon(Icons.cable), label: const Text('إسناد الجهاز'),
              ),
              const Divider(height: 28),
              const Text('الأجهزة المرتبطة حالياً', style: TextStyle(fontWeight: FontWeight.bold)),
              if (used.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('لا توجد أجهزة مرتبطة بهذا السويتش.')),
              for (final p in used) ListTile(
                dense: true, leading: const Icon(Icons.computer),
                title: Text('منفذ ${p['port_number']} — ${p['device_name'] ?? 'جهاز'}'),
                subtitle: Text(p['asset_number']?.toString() ?? ''),
                trailing: IconButton(tooltip: 'إلغاء ربط المنفذ', icon: const Icon(Icons.link_off),
                  onPressed: () async {
                    try {
                      await _service.unassign(p['id'].toString(), actorId: widget.user.id, username: widget.user.username);
                      if (ctx.mounted) Navigator.pop(ctx);
                      await _load();
                    } catch (e) {
                      if (ctx.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إلغاء الربط: $e')));
                    }
                  }),
              ),
            ],
          ))),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
        ));
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر فتح إدارة المنافذ: $e')));
    }
  }

  Widget _switchCard(Map<String,Object?> sw){
    final meta=_meta(sw),assigned=_assigned(sw['id'].toString());
    final count=(sw['ports_count'] as num?)?.toInt()??0;
    final byPort={for(final p in assigned)(p['port_number'] as num).toInt():p};
    final floor=meta['floor']?.toString().trim()??'';
    final networkNumber=meta['network_number']?.toString().trim()??'';
    return Card(margin:const EdgeInsets.only(bottom:12),child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Row(children:[
        const Icon(Icons.settings_ethernet,size:26),const SizedBox(width:10),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(sw['switch_number'].toString()+' — '+sw['name'].toString(),style:const TextStyle(fontWeight:FontWeight.bold,fontSize:16)),
          Text('الطابق: '+(floor.isEmpty?'غير محدد':floor)+' • رقم الشبكة: '+(networkNumber.isEmpty?'—':networkNumber)),
        ])),
        if(_canEdit)IconButton(tooltip:'إنشاء سجل المنافذ',onPressed:()=>_initializePorts(sw),icon:const Icon(Icons.grid_4x4)),
        if(_canEdit)IconButton(tooltip:'إسناد الأجهزة وإدارة المنافذ',onPressed:()=>_managePorts(sw),icon:const Icon(Icons.cable)),
        if(_canEdit)IconButton(tooltip:'تحديد الشبكة والطابق',onPressed:()=>_editMetadata(sw),icon:const Icon(Icons.edit_location_alt_outlined)),
      ]),
      const Divider(),
      Wrap(spacing:8,runSpacing:8,children:List.generate(count,(i){
        final n=i+1,p=byPort[n],used=p!=null;
        final label=used?'منفذ '+n.toString()+': '+(p['device_name']?.toString()??'جهاز'):'منفذ '+n.toString()+': فارغ';
        return Chip(avatar:Icon(used?Icons.computer:Icons.portable_wifi_off,size:16),label:Text(label));
      })),
      Align(alignment:Alignment.centerLeft,child:Text('منافذ مستخدمة '+assigned.length.toString()+' من '+count.toString(),style:Theme.of(context).textTheme.bodySmall)),
    ])));
  }

  Widget _networkGroup(Map<String,Object?> network){
    final switches=_forNetwork(network['id'].toString());
    return Card(margin:const EdgeInsets.only(bottom:16),child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Row(children:[const Icon(Icons.hub_outlined,size:28),const SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(network['name']?.toString()??'شبكة',style:const TextStyle(fontWeight:FontWeight.bold,fontSize:18)),
        Text(_networkLabel(network)),
      ])),Chip(label:Text(switches.length.toString()+' سويتش'))]),
      const Divider(),
      if(switches.isEmpty)const Text('لم يتم ربط سويتش بهذه الشبكة بعد.')
      else for(final sw in switches)_switchCard(sw),
    ])));
  }

  @override
  Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Padding(padding:const EdgeInsets.all(20),child:_loading?const Center(child:CircularProgressIndicator()):ListView(children:[
    Row(children:[Expanded(child:Text('خريطة الشبكة المحلية',style:Theme.of(context).textTheme.headlineSmall)),IconButton(onPressed:_load,tooltip:'تحديث',icon:const Icon(Icons.refresh))]),
    const Text('خريطة محلية تُبنى تلقائياً من التوصيلات التي تسجلها في البرنامج، دون مسح فعلي للشبكة أو إرسال بيانات إلى الخارج.'),
    const SizedBox(height:16),
    _topologySection(),
    if(_networks.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(16),child:Text('أضف أنواع الشبكات أولاً من قسم الشبكات.'))),
    for(final n in _networks)_networkGroup(n),
    if(_unlinked().isNotEmpty)Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('سويتشات غير مرتبطة بشبكة',style:TextStyle(fontWeight:FontWeight.bold,fontSize:17)),
      const SizedBox(height:8),
      for(final sw in _unlinked())_switchCard(sw),
    ]))),
  ])));
}


class _NetworkTopologyPainter extends CustomPainter {
  const _NetworkTopologyPainter({
    required this.graph,
    required this.layout,
    required this.colors,
    required this.textTheme,
  });

  final NetworkTopologyGraph graph;
  final NetworkTopologyLayout layout;
  final ColorScheme colors;
  final TextTheme textTheme;

  static const double _nodeWidth = 176;
  static const double _nodeHeight = 88;

  Color _edgeColor(String status) => switch (status) {
    'installed' => colors.primary,
    'spare' => colors.tertiary,
    'faulty' || 'removed' => colors.error,
    'disconnected' => colors.outline,
    _ => colors.outlineVariant,
  };

  String _typeLabel(String type) => switch (type) {
    'switch_port' => 'منفذ سويتش',
    'outlet_jack' => 'واجهة مقبس الشبكة',
    'outlet_back' => 'الجهة الخلفية للمقبس',
    'patch_panel_port' => 'منفذ Patch Panel',
    'device' => 'جهاز',
    _ => 'نقطة اتصال',
  };

  TextPainter _textPainter(
    String value,
    TextStyle style, {
    int maxLines = 1,
    TextAlign textAlign = TextAlign.center,
  }) {
    final painter = TextPainter(
      text: TextSpan(text: value, style: style),
      textDirection: TextDirection.rtl,
      textAlign: textAlign,
      maxLines: maxLines,
      ellipsis: '…',
    );
    return painter;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final nodeByKey = {for (final node in graph.nodes) node.key: node};
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;

    for (var index = 0; index < graph.edges.length; index++) {
      final edge = graph.edges[index];
      final from = layout.positions[edge.fromKey];
      final to = layout.positions[edge.toKey];
      if (from == null || to == null) continue;

      final start = Offset(from.x + _nodeWidth / 2, from.y + _nodeHeight / 2);
      final end = Offset(to.x + _nodeWidth / 2, to.y + _nodeHeight / 2);
      final middleX = (start.dx + end.dx) / 2;
      final curveOffset = ((index % 3) - 1) * 12.0;
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..cubicTo(
          middleX, start.dy + curveOffset,
          middleX, end.dy + curveOffset,
          end.dx, end.dy,
        );
      linePaint.color = _edgeColor(edge.status);
      canvas.drawPath(path, linePaint);

      final labelText = edge.cableNumber;
      final labelPainter = _textPainter(
        labelText,
        (textTheme.labelSmall ?? const TextStyle()).copyWith(
          color: colors.onSurface,
          fontWeight: FontWeight.w700,
          fontSize: 10,
        ),
      );
      labelPainter.layout(maxWidth: 118);
      final labelCenter = Offset(
        (start.dx + 3 * middleX + end.dx) / 5,
        (start.dy + end.dy) / 2 + curveOffset,
      );
      final labelRect = Rect.fromCenter(
        center: labelCenter,
        width: labelPainter.width + 14,
        height: labelPainter.height + 8,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(labelRect, const Radius.circular(8)),
        Paint()..color = colors.surface,
      );
      labelPainter.paint(
        canvas,
        Offset(labelRect.left + 7, labelRect.top + 4),
      );
    }

    final nodeFill = Paint()..color = colors.surfaceContainerHighest;
    final nodeBorder = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = colors.outlineVariant;

    for (final node in graph.nodes) {
      final point = layout.positions[node.key];
      if (point == null) continue;
      final rect = Rect.fromLTWH(
        point.x, point.y, _nodeWidth, _nodeHeight,
      );
      final rounded = RRect.fromRectAndRadius(
        rect,
        const Radius.circular(13),
      );
      canvas.drawRRect(rounded, nodeFill);
      canvas.drawRRect(rounded, nodeBorder);

      final typePainter = _textPainter(
        _typeLabel(node.type),
        (textTheme.labelSmall ?? const TextStyle()).copyWith(
          color: colors.primary,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      );
      typePainter.layout(maxWidth: _nodeWidth - 16);
      typePainter.paint(
        canvas,
        Offset(rect.left + (rect.width - typePainter.width) / 2,
            rect.top + 9),
      );

      final labelPainter = _textPainter(
        node.label,
        (textTheme.bodySmall ?? const TextStyle()).copyWith(
          color: colors.onSurface,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        maxLines: 2,
      );
      labelPainter.layout(maxWidth: _nodeWidth - 18);
      labelPainter.paint(
        canvas,
        Offset(rect.left + (rect.width - labelPainter.width) / 2,
            rect.top + 30),
      );

      if (node.connectionCount > 1) {
        final countPainter = _textPainter(
          '${node.connectionCount} وصلات',
          (textTheme.labelSmall ?? const TextStyle()).copyWith(
            color: colors.onSurfaceVariant,
            fontSize: 9,
          ),
        );
        countPainter.layout(maxWidth: _nodeWidth - 12);
        countPainter.paint(
          canvas,
          Offset(rect.left + (rect.width - countPainter.width) / 2,
              rect.bottom - 15),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _NetworkTopologyPainter oldDelegate) => true;
}
