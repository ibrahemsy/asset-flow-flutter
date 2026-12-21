/// Curated suggestions for common IT asset, component and inventory values.
/// Every catalog is a suggestion list: the user may still enter any new value.
class AssetFlowFieldOptions {
  static const assetTypes = <String>[
    'حاسوب مكتبي', 'حاسوب محمول', 'Workstation', 'Mini PC',
    'حاسوب', 'خادم', 'شاشة حاسوب', 'شاشة عرض تفاعلية', 'شاشة',
    'جهاز عرض (Projector)', 'جهاز عرض',
    'طابعة', 'طابعة متعددة الوظائف', 'فاكس', 'ماسح ضوئي', 'بلوتر / راسم مخططات',
    'راوتر', 'سويتش', 'مودم', 'نقطة وصول لاسلكية', 'هاتف مكتبي',
    'DVR', 'NVR', 'كاميرا مراقبة', 'جدار ناري Firewall', 'Hub', 'خزانة اتصالات Rack', 'لوحة توزيع Patch Panel',
    'وحدة تخزين خارجية HDD', 'وحدة تخزين خارجية SSD', 'USB Flash', 'NAS',
    'فأرة', 'لوحة مفاتيح', 'سماعات', 'كاميرا ويب', 'ميكروفون', 'قارئ بطاقات', 'USB Hub',
    'UPS', 'وحدة توزيع كهرباء (PDU)', 'شاحن', 'محول طاقة',
    'بطارية لابتوب', 'بطارية CMOS', 'قاعدة تبريد', 'Docking Station', 'حقيبة لابتوب',
    'جهاز علمي / قياس', 'معدات ورشة', 'جهاز آخر',
  ];

  static const assetCategories = <String>[
    'أجهزة حاسوب', 'أجهزة شبكات', 'طابعات وماسحات', 'شاشات وأجهزة عرض',
    'كاميرات وأنظمة مراقبة', 'تخزين ووسائط', 'طاقة وكهرباء', 'ملحقات',
    'أجهزة هاتف واتصالات', 'معدات علمية وقياس', 'معدات ورشة', 'أخرى',
  ];

  static const manufacturers = <String>[
    'Acer', 'Adata', 'AMD', 'Apple', 'APC', 'Aruba', 'ASRock', 'ASUS',
    'Axis', 'BenQ', 'Brother', 'Canon', 'Cisco', 'Cooler Master', 'Corsair',
    'Crucial', 'D-Link', 'Dell', 'Eaton', 'Epson', 'Exide', 'Fortinet',
    'Fujitsu', 'Gigabyte', 'Hikvision', 'HPE', 'Huawei', 'Intel', 'Juniper',
    'Kingston', 'Kyocera', 'Lenovo', 'LG', 'Logitech', 'MikroTik', 'Microsoft',
    'MSI', 'Netgear', 'NVIDIA', 'Panasonic', 'Philips', 'QNAP', 'Razer',
    'Ricoh', 'Samsung', 'SanDisk', 'Seagate', 'Sharp', 'Sony', 'Synology',
    'TCL', 'TP-Link', 'Toshiba', 'Ubiquiti', 'Western Digital', 'Xerox', 'Zebra',
    'Anker', 'Belkin', 'CyberPower', 'Dahua', 'Fluke', 'Grandstream',
    'Honeywell', 'Keysight', 'Legrand', 'Panduit', 'Poly', 'Rittal',
    'Schneider Electric', 'Siemens', 'StarTech', 'Vertiv', 'Vivotek', 'Yealink',
  ];

  static const desktopModels = <String>[
    'Dell OptiPlex', 'Dell OptiPlex 7010', 'Dell OptiPlex 7020', 'Dell Precision',
    'HP ProDesk', 'HP ProDesk 600 G6', 'HP EliteDesk 800 G8', 'HP EliteDesk 800 G9',
    'Lenovo ThinkCentre', 'Lenovo ThinkCentre M70q Gen 4', 'Lenovo ThinkCentre M90q Gen 4',
    'Lenovo ThinkStation', 'ASUS ExpertCenter', 'Acer Veriton', 'Apple Mac mini',
  ];
  static const laptopModels = <String>[
    'Dell Latitude', 'Dell Latitude 5420', 'Dell Latitude 5430', 'Dell Latitude 5440', 'Dell Latitude 5450',
    'Dell Latitude 5540', 'Dell Latitude 5550', 'Dell Precision', 'Dell XPS',
    'HP 250 G9', 'HP 250 G10', 'HP ProBook', 'HP ProBook 450 G9', 'HP ProBook 450 G10',
    'HP EliteBook', 'HP EliteBook 840 G9', 'HP EliteBook 840 G10', 'HP EliteBook 840 G11',
    'HP ZBook', 'Lenovo ThinkPad', 'Lenovo ThinkPad T14 Gen 4', 'Lenovo ThinkPad T14 Gen 5',
    'Lenovo ThinkPad E14 Gen 5', 'Lenovo ThinkPad X1 Carbon Gen 12', 'Lenovo ThinkBook', 'Lenovo IdeaPad',
    'ASUS ExpertBook', 'ASUS VivoBook', 'ASUS ZenBook', 'Acer TravelMate',
    'Acer Aspire', 'Acer Swift', 'Apple MacBook Air', 'Apple MacBook Pro',
    'Microsoft Surface Laptop',
  ];
  static const workstationModels = <String>[
    'Dell Precision Tower', 'Dell Precision 3660 Tower', 'Dell Precision 5860 Tower',
    'HP Z Workstation', 'HP Z2 G9 Tower', 'HP Z4 G5', 'Lenovo ThinkStation',
    'Lenovo ThinkStation P3', 'Lenovo ThinkStation P5', 'Fujitsu CELSIUS',
  ];
  static const serverModels = <String>[
    'Dell PowerEdge', 'Dell PowerEdge R650', 'Dell PowerEdge R750', 'Dell PowerEdge R760',
    'Dell PowerEdge T550', 'HPE ProLiant', 'HPE ProLiant DL360 Gen 10',
    'HPE ProLiant DL380 Gen 10', 'HPE ProLiant DL360 Gen 11', 'HPE ProLiant DL380 Gen 11',
    'Lenovo ThinkSystem', 'Lenovo ThinkSystem SR650', 'Lenovo ThinkSystem SR650 V3',
    'Cisco UCS', 'Fujitsu PRIMERGY',
  ];
  static const printerModels = <String>[
    'HP LaserJet', 'HP LaserJet Pro M404dn', 'HP LaserJet Pro M428fdw',
    'HP LaserJet Enterprise M507dn', 'HP LaserJet Enterprise M608dn',
    'HP OfficeJet', 'HP DeskJet', 'Canon imageRUNNER', 'Canon imageRUNNER ADVANCE DX C3830',
    'Canon i-SENSYS', 'Canon PIXMA', 'Canon MAXIFY', 'Epson EcoTank L3250',
    'Epson EcoTank L4260', 'Epson WorkForce WF-4830', 'Epson SureColor',
    'Brother HL-L5210DN', 'Brother DCP', 'Brother MFC-L8900CDW',
    'Kyocera ECOSYS', 'Xerox VersaLink', 'Xerox WorkCentre', 'Ricoh IM', 'Zebra ZD421',
  ];
  static const networkModels = <String>[
    'Cisco Catalyst', 'Cisco Catalyst 2960X', 'Cisco Catalyst 9200L',
    'Cisco Catalyst 9300', 'Cisco Catalyst 9500', 'Cisco Nexus 93180',
    'Cisco Meraki', 'HPE Aruba CX', 'Aruba CX 6100', 'Aruba CX 6200F',
    'Aruba CX 6300M', 'Aruba Instant On', 'Juniper EX', 'Ubiquiti UniFi Switch',
    'Ubiquiti USW-24-PoE', 'Ubiquiti USW-Pro-24', 'Ubiquiti UniFi Dream Machine',
    'TP-Link JetStream', 'TP-Link TL-SG3428X', 'TP-Link Omada',
    'MikroTik CRS326-24G-2S+RM', 'MikroTik CRS328-24P-4S+RM',
    'MikroTik RB4011', 'MikroTik CCR2004', 'Fortinet FortiGate',
    'Fortinet FortiSwitch', 'Netgear ProSAFE',
  ];
  static const routerModels = <String>[
    'Cisco ISR 1100 Series', 'Cisco ISR 4331', 'Cisco ISR 4351',
    'Cisco ASR 1001-X', 'MikroTik RB5009UG+S+IN', 'MikroTik RB4011',
    'MikroTik CCR2004', 'MikroTik CCR2116', 'TP-Link ER605',
    'TP-Link ER7206', 'Ubiquiti EdgeRouter 4', 'Ubiquiti UniFi Dream Machine',
    'Huawei AR6121', 'Fortinet FortiGate 40F',
  ];
  static const accessPointModels = <String>[
    'Ubiquiti UniFi U6-Lite', 'Ubiquiti UniFi U6-Pro', 'Ubiquiti UniFi U7-Pro',
    'Aruba AP-505', 'Aruba AP-515', 'Aruba AP-635',
    'Cisco Catalyst 9105AXI', 'Cisco Catalyst 9115AXI',
    'TP-Link Omada EAP610', 'TP-Link Omada EAP650', 'TP-Link Omada EAP670',
    'MikroTik cAP ax', 'MikroTik wAP ac',
  ];
  static const modemModels = <String>[
    'Huawei EchoLife HG8245', 'Huawei OptiXstar EG8145',
    'TP-Link Archer VR400', 'TP-Link Archer VR600',
    'ZTE ZXHN F680', 'Nokia G-2425G-A', 'D-Link DSL-2888A',
  ];
  static const phoneModels = <String>[
    'Cisco IP Phone 7800 Series', 'Cisco IP Phone 8841', 'Cisco IP Phone 8851',
    'Yealink T31P', 'Yealink T46U', 'Yealink T54W',
    'Grandstream GRP2602', 'Grandstream GRP2614',
    'Poly VVX 350', 'Poly VVX 450',
  ];
  static const cameraModels = <String>[
    'Hikvision DS-2CD', 'Hikvision DS-2DE PTZ',
    'Dahua IPC-HDW', 'Dahua IPC-HFW',
    'Axis P Series', 'Ubiquiti UniFi Protect G5',
    'Vivotek IB Series', 'Bosch FLEXIDOME',
  ];
  static const recorderModels = <String>[
    'Hikvision DS-7600 Series', 'Hikvision DS-7700 Series',
    'Hikvision DS-9600 Series', 'Dahua XVR Series', 'Dahua NVR 5xxx Series',
  ];
  static const nasModels = <String>[
    'Synology DiskStation DS223', 'Synology DiskStation DS923+',
    'Synology DiskStation DS1522+', 'QNAP TS-464', 'QNAP TS-673A',
    'QNAP TVS-h674', 'Western Digital My Cloud EX2 Ultra',
  ];
  static const projectorModels = <String>[
    'Epson EB-2250U', 'Epson EB-L630U', 'BenQ MH733',
    'BenQ LU930', 'Sony VPL-PHZ', 'NEC P Series',
  ];
  static const upsModels = <String>[
    'APC Smart-UPS SMT1500', 'APC Smart-UPS SRT3000',
    'APC Back-UPS Pro', 'Eaton 5PX', 'Eaton 9PX',
    'CyberPower PR1500', 'Vertiv Liebert GXT5',
  ];

  static const monitorModels = <String>[
    'Dell UltraSharp', 'Dell U2723QE', 'Dell P2422H', 'Dell P Series',
    'HP E Series', 'HP E24 G5', 'HP Z Display', 'Lenovo ThinkVision',
    'Lenovo T24i', 'Samsung ViewFinity', 'Samsung S24A600', 'LG UltraGear',
    'ASUS ProArt', 'BenQ DesignVue',
  ];
  static const storageModels = <String>[
    'Samsung 870 EVO', 'Samsung 980 PRO', 'Samsung 990 PRO', 'WD Blue', 'WD Black',
    'WD Black SN850X', 'WD Blue SN580', 'WD Red', 'Seagate BarraCuda',
    'Seagate IronWolf', 'Seagate Exos X', 'Kingston KC3000', 'Kingston NV2',
    'Crucial MX500', 'Crucial P3 Plus', 'SanDisk Extreme Portable',
  ];

  static const componentTypes = <String>[
    'RAM', 'HDD', 'SSD', 'NVMe', 'CPU', 'GPU', 'كرت صوت', 'كرت شبكة',
    'كرت Wi-Fi', 'اللوحة الأم', 'مروحة', 'مشتت حراري', 'مزود طاقة',
    'بطارية لابتوب', 'بطارية CMOS', 'شاحن', 'محول طاقة', 'قاعدة تبريد',
    'Docking Station', 'BIOS/UEFI', 'وحدة تخزين', 'أخرى',
  ];

  static const cableTypes = <String>[
    'Cat5', 'Cat5e', 'Cat6', 'Cat6A', 'Cat7', 'Cat7A', 'Cat8',
    'Single-Mode Fiber OS2', 'Multi-Mode Fiber OM1', 'Multi-Mode Fiber OM2',
    'Multi-Mode Fiber OM3', 'Multi-Mode Fiber OM4', 'DAC', 'AOC',
    'Coaxial', 'Telephone Cable', 'USB', 'HDMI',
  ];
  static const networkTypes = <String>[
    'شبكة داخلية LAN', 'إنترنت WAN', 'شبكة خوادم', 'شبكة موظفين',
    'شبكة ضيوف', 'شبكة كاميرات CCTV', 'شبكة هواتف IP',
    'شبكة إدارة الأجهزة', 'شبكة لاسلكية Wi-Fi', 'شبكة خاصة', 'شبكة احتياطية', 'أخرى',
  ];

  static const networkUsageTypes = <String>[
    'شبكة محلية LAN', 'إنترنت WAN', 'مشترك',
    'هواتف IP / VoIP', 'كاميرات مراقبة CCTV', 'شبكة خاصة', 'احتياطي',
    'شبكة لاسلكية Wi-Fi', 'شبكة الخوادم ومراكز البيانات', 'شبكة الضيوف',
    'شبكة إدارة الأجهزة', 'شبكة صوت واتصالات', 'التحكم بالدخول والأبواب',
    'أجهزة إنترنت الأشياء IoT', 'شبكة النسخ الاحتياطي', 'أخرى',
  ];

  static const inventoryCategories = <String>[
    'مستهلكات', 'حبر', 'تونر', 'قطعة غيار', 'مكونات حاسوب',
    'معدات شبكات', 'كابلات', 'ملحقات حاسوب', 'ملحقات طابعات',
    'بطاريات ومصادر طاقة', 'أدوات', 'مواد صيانة', 'أخرى',
  ];
  static const units = <String>[
    'قطعة', 'عبوة', 'علبة', 'متر', 'لتر', 'كيلوغرام', 'غرام',
    'مجموعة', 'رزمة', 'بكرة', 'صندوق',
  ];

  static List<String> _filterModelsByManufacturer(List<String> values, String manufacturer) {
    final brand=manufacturer.trim().toLowerCase();
    if(brand.isEmpty) return values;
    return values.where((value)=>value.toLowerCase().contains(brand)).toList();
  }

  static List<String> modelsForAssetType(String type, {String manufacturer = ''}) =>
      _filterModelsByManufacturer(_modelsForAssetType(type),manufacturer);

  static List<String> _modelsForAssetType(String type) {
    final value = type.toLowerCase();
    if (value.contains('خادم') || value == 'server') return serverModels;
    if (value.contains('محمول') || value.contains('لابتوب') || value.contains('laptop')) return laptopModels;
    if (value.contains('workstation')) return workstationModels;
    if (value.contains('مكتبي') || value.contains('mini pc') || value.contains('desktop')) return desktopModels;
    if (value.contains('طابعة') || value.contains('فاكس') || value.contains('بلوتر') || value.contains('ماسح')) return printerModels;
    if (value.contains('جدار ناري') || value.contains('firewall')) return <String>['Fortinet FortiGate 40F', 'Fortinet FortiGate 60F', 'Fortinet FortiGate 100F', 'Cisco Firepower 1000', 'Sophos XGS Series'];
    if (value.contains('dvr') || value.contains('nvr')) return recorderModels;
    if (value.contains('نقطة وصول') || value.contains('access point') || value == 'ap') return accessPointModels;
    if (value.contains('راوتر') || value.contains('router')) return routerModels;
    if (value.contains('مودم') || value.contains('modem')) return modemModels;
    if (value.contains('سويتش') || value == 'hub' || value.contains('switch')) return networkModels;
    if (value.contains('nas')) return nasModels;
    if (value.contains('تخزين') || value.contains('ssd') || value.contains('hdd')) return storageModels;
    if (value.contains('كاميرا ويب')) return <String>['Logitech C920', 'Logitech C922', 'Logitech Brio 4K', 'Poly Studio P5'];
    if (value.contains('كاميرا')) return cameraModels;
    if (value.contains('firewall') || value.contains('جدار ناري')) return <String>['Fortinet FortiGate 40F', 'Fortinet FortiGate 60F', 'Fortinet FortiGate 100F', 'Cisco Firepower 1000', 'Sophos XGS Series'];
    if (value == 'hub' || value.contains('سويتش') || value.contains('راوتر') || value.contains('مودم') || value.contains('نقطة وصول') || value.contains('شبكة')) return networkModels;
    if (value.contains('rack') || value.contains('راك')) return <String>['APC NetShelter SX 42U', 'APC NetShelter WX 12U', 'Rittal TS IT 42U', 'Schneider Easy Rack 42U'];
    if (value.contains('patch panel') || value.contains('لوحة توزيع')) return <String>['Legrand 24-Port Cat6', 'Panduit 48-Port Cat6A', 'Nexans 24-Port Fiber', 'StarTech 24-Port Cat6'];
    if (value.contains('pdu') || value.contains('توزيع كهرباء')) return <String>['APC Metered Rack PDU', 'Eaton ePDU', 'Vertiv Geist PDU', 'Raritan PX'];
    if (value.contains('ups')) return upsModels;
    if (value.contains('كاميرا')) return <String>['Hikvision DS-2CD', 'Dahua IPC', 'Axis P Series', 'Ubiquiti UniFi Protect'];
    if (value.contains('هاتف')) return phoneModels;
    if (value.contains('جهاز عرض') || value.contains('projector')) return projectorModels;
    if (value.contains('بطارية')) return <String>['Dell 3-Cell Battery', 'Dell 4-Cell Battery', 'HP Long Life Battery', 'Lenovo ThinkPad Battery', 'CR2032 CMOS'];
    if (value.contains('شاحن') || value.contains('محول طاقة')) return <String>['Dell 65W USB-C', 'Dell 90W AC Adapter', 'HP 65W USB-C', 'Lenovo 65W USB-C', 'Apple 67W USB-C'];
    if (value.contains('سماعات') || value.contains('ميكروفون')) return <String>['Logitech H390', 'Logitech Zone Wired', 'Poly Blackwire 3325', 'Jabra Evolve2'];
    if (value.contains('dock')) return <String>['Dell WD19', 'Dell WD22TB4', 'HP Thunderbolt Dock G4', 'Lenovo ThinkPad Universal USB-C Dock'];
    if (value.contains('قاعدة تبريد')) return <String>['Cooler Master NotePal', 'DeepCool Multi Core X6', 'Thermaltake Massive 20'];
    if (value.contains('فأرة')) return <String>['Logitech B100', 'Logitech M185', 'Logitech M720', 'Logitech MX Master 3S', 'Dell MS116'];
    if (value.contains('لوحة مفاتيح')) return <String>['Logitech K120', 'Logitech K380', 'Logitech MX Keys', 'Dell KB216'];
    if (value.contains('usb hub')) return <String>['Anker 4-Port USB 3.0 Hub', 'TP-Link UH720', 'StarTech 7-Port USB Hub'];
    return <String>{
      ...desktopModels, ...laptopModels, ...serverModels, ...printerModels,
      ...networkModels, ...monitorModels, ...storageModels,
    }.toList();
  }

  static List<String> suggestionsForField(
    String fieldKey, {
    String assetType = '',
    String componentType = '',
    String manufacturer = '',
  }) {
    final key = fieldKey.toLowerCase();
    if (key == 'asset_type') return assetTypes;
    if (key == 'category') return assetCategories;
    if (key == 'component_type') return componentTypes;
    if (key == 'cable_type') return cableTypes;
    if (key == 'network_type') return networkTypes;
    if (key == 'network_usage_type') return networkUsageTypes;
    if (key.contains('manufacturer')) return manufacturers;
    if (key == 'model') return modelsForAssetType(assetType,manufacturer:manufacturer);
    if (key == 'component_model' || key == 'model_component') {
      final component = componentType.toLowerCase();
      final options = <String>[];
      if(component.contains('ram')) {
        options.addAll([
          'Kingston Fury DDR4', 'Kingston Fury DDR5', 'Corsair Vengeance DDR4',
          'Corsair Vengeance DDR5', 'Crucial DDR4', 'Crucial DDR5',
          'Samsung DDR4', 'Samsung DDR5', 'Hynix DDR4', 'Hynix DDR5',
        ]);
      } else if(component.contains('cpu')) {
        options.addAll([
          'Intel Core i3', 'Intel Core i5', 'Intel Core i7', 'Intel Core i9',
          'Intel Xeon', 'AMD Ryzen 5', 'AMD Ryzen 7', 'AMD Ryzen 9', 'AMD EPYC',
        ]);
      } else if(component.contains('gpu')) {
        options.addAll(['NVIDIA GeForce RTX', 'NVIDIA RTX A Series', 'AMD Radeon RX', 'Intel Arc']);
      } else if(component.contains('بطارية')) {
        options.addAll(['Dell 3-Cell Battery', 'Dell 4-Cell Battery', 'HP Long Life Battery', 'Lenovo ThinkPad Battery', 'CR2032 CMOS']);
      } else if(component.contains('مزود طاقة')) {
        options.addAll(['Corsair RM750e', 'Corsair RM850x', 'Seasonic Focus GX-750', 'Cooler Master MWE 650', 'EVGA 650 GQ']);
      } else if(component.contains('شبكة') || component.contains('wi-fi')) {
        options.addAll(['Intel I210-T1', 'Intel X550-T2', 'Intel AX210', 'Intel AX211', 'TP-Link Archer TX3000E', 'ASUS PCE-AXE59BT']);
      } else if(component.contains('اللوحة الأم')) {
        options.addAll(['ASUS PRIME Series', 'ASUS TUF Gaming', 'ASUS ROG Strix', 'MSI PRO Series', 'MSI MAG Series', 'Gigabyte B Series']);
      } else if(component.contains('مروحة')) {
        options.addAll(['Noctua NF-A12x25', 'Cooler Master SickleFlow 120', 'Arctic P12 PWM']);
      } else if(component.contains('مشتت')) {
        options.addAll(['Noctua NH-D15', 'DeepCool AK620', 'Cooler Master Hyper 212']);
      } else if(component.contains('كرت صوت')) {
        options.addAll(['Creative Sound Blaster Audigy', 'Creative Sound Blaster AE', 'ASUS Xonar']);
      } else if(component.contains('شاحن') || component.contains('محول')) {
        options.addAll(['Dell 65W USB-C', 'Dell 90W AC Adapter', 'HP 65W USB-C', 'Lenovo 65W USB-C', 'Apple 67W USB-C']);
      } else if(component.contains('قاعدة تبريد')) {
        options.addAll(['Cooler Master NotePal', 'DeepCool Multi Core X6', 'Thermaltake Massive 20']);
      } else {
        options.addAll(storageModels);
      }
      return _filterModelsByManufacturer(options,manufacturer);
    }
    if (key == 'cpu_model') return _filterModelsByManufacturer(<String>[
      'Intel Core i3', 'Intel Core i5', 'Intel Core i7', 'Intel Core i9',
      'Intel Xeon', 'AMD Ryzen 3', 'AMD Ryzen 5', 'AMD Ryzen 7',
      'AMD Ryzen 9', 'AMD EPYC',
    ],manufacturer);
    if (key == 'gpu_model') return _filterModelsByManufacturer(<String>[
      'NVIDIA GeForce RTX', 'NVIDIA GeForce RTX 3060', 'NVIDIA GeForce RTX 4060',
      'NVIDIA GeForce RTX 4070', 'NVIDIA RTX A Series', 'NVIDIA Quadro',
      'AMD Radeon RX', 'AMD Radeon Pro', 'Intel Arc',
    ],manufacturer);
    if (key == 'monitor_model') return _filterModelsByManufacturer(monitorModels,manufacturer);
    if (key == 'camera_model') return _filterModelsByManufacturer(<String>[
      'Hikvision DS-2CD', 'Hikvision DS-2DE PTZ', 'Dahua IPC-HDW',
      'Dahua IPC-HFW', 'Axis P Series', 'Ubiquiti UniFi Protect G5',
    ],manufacturer);
    if (key == 'keyboard_model') return _filterModelsByManufacturer(<String>[
      'Logitech K120', 'Logitech K380', 'Logitech K580', 'Logitech MX Keys',
      'Dell KB216', 'HP 125 Wired Keyboard', 'Microsoft Wired Keyboard 600',
    ],manufacturer);
    if (key == 'mouse_model') return _filterModelsByManufacturer(<String>[
      'Logitech B100', 'Logitech M90', 'Logitech M185', 'Logitech M720',
      'Logitech MX Master 3S', 'Dell MS116', 'HP 1000 Wired Mouse',
    ],manufacturer);
    if (key == 'processor') return _filterModelsByManufacturer(<String>[
      'Intel Core i3', 'Intel Core i5', 'Intel Core i7', 'Intel Core i9',
      'Intel Xeon', 'AMD Ryzen 3', 'AMD Ryzen 5', 'AMD Ryzen 7',
      'AMD Ryzen 9', 'AMD EPYC',
    ],manufacturer);
    if (key == 'ram_type') return <String>['DDR3', 'DDR3L', 'DDR4', 'DDR5', 'LPDDR4', 'LPDDR5', 'ECC DDR4', 'ECC DDR5'];
    if (key == 'storage_type' || key == 'external_drive_type') return <String>['HDD', 'SSD SATA', 'SSD NVMe', 'M.2 NVMe', 'USB Flash', 'NAS'];
    if (key == 'printer_type') return <String>['ليزر أحادي اللون', 'ليزر ملون', 'نفث حبر', 'حرارية', 'مصفوفة نقطية', 'بلوتر'];
    if (key == 'printer_connection') return <String>['USB', 'Ethernet', 'Wi-Fi', 'USB + Ethernet', 'Wi-Fi Direct'];
    if (key == 'printer_ink_system') return <String>['خراطيش حبر', 'خزان حبر', 'تونر', 'شريط حراري'];
    if (key == 'printer_color') return <String>['ملون', 'أبيض وأسود'];
    if (key == 'printer_functions') return <String>['طباعة فقط', 'طباعة ونسخ', 'طباعة ومسح', 'طباعة ونسخ ومسح', 'طباعة ونسخ ومسح وفاكس'];
    if (key == 'printer_paper_width') return <String>['A4', 'A3', 'A3+', 'A2', 'A1', 'A0', 'Letter', 'Legal', 'Roll 24 inch', 'Roll 36 inch'];
    if (key == 'printer_capability' || key == 'scanner_capability' || key == 'switch_poe' || key == 'switch_vlan' || key == 'router_wireless' || key == 'projector_wireless') return <String>['نعم', 'لا'];
    if (key == 'camera') return <String>['كاميرا مدمجة', 'كاميرا خارجية', 'لا يوجد'];
    if (key == 'camera_resolution') return <String>['2 MP (1080p)', '4 MP', '5 MP', '8 MP (4K)', '12 MP'];
    if (key == 'camera_storage') return <String>['NVR', 'DVR', 'NAS', 'بطاقة microSD', 'سحابي (إن توفر)'];
    if (key == 'monitor_size') return <String>['19 inch', '21.5 inch', '22 inch', '23.8 inch', '24 inch', '27 inch', '32 inch', '43 inch', '55 inch'];
    if (key == 'ups_capacity') return <String>['650 VA', '850 VA', '1000 VA', '1500 VA', '2000 VA', '3000 VA', '5 kVA', '10 kVA'];
    if (key == 'ups_output_voltage') return <String>['110 V', '120 V', '220 V', '230 V', '240 V'];
    if (key == 'ups_runtime') return <String>['5 دقائق', '10 دقائق', '15 دقيقة', '30 دقيقة', 'ساعة', 'حسب الحمل'];
    if (key == 'phone_storage') return <String>['32 GB', '64 GB', '128 GB', '256 GB', '512 GB', '1 TB'];
    if (key == 'equipment_condition') return <String>['جديد', 'ممتاز', 'جيد جداً', 'جيد', 'يحتاج صيانة', 'تالف'];
    if (key == 'equipment_safety_check') return <String>['اجتاز الفحص', 'يحتاج فحصاً', 'غير آمن للتشغيل', 'غير مطلوب'];
    if (key == 'projector_brightness') return <String>['2000 ANSI Lumens', '3000 ANSI Lumens', '4000 ANSI Lumens', '5000 ANSI Lumens', '6000 ANSI Lumens'];
    if (key == 'measurement_unit') return <String>['V', 'A', 'W', 'kW', 'Ω', '°C', 'bar', 'mm', 'cm', 'm', 'kg', 'Hz'];
    if (key == 'storage_location') return <String>['داخلي', 'خارجي'];
    if (key == 'router_wan') return <String>['Ethernet RJ45', 'SFP', 'SFP+', 'Combo RJ45/SFP', 'DSL', 'Fiber WAN'];
    if (key == 'measurement_type') return <String>['ملتيميتر', 'Clamp Meter', 'Oscilloscope', 'Power Meter', 'Temperature Meter', 'Pressure Gauge', 'Network Tester'];
    if (key == 'printer_cartridge_models') return <String>['HP 12A', 'HP 85A', 'HP 05A', 'HP 26A', 'HP 26X', 'Canon 725', 'Canon 737', 'Brother TN-2410', 'Epson 103'];
    if (key == 'rack_type') return <String>['Floor Standing', 'Wall Mount', 'Open Frame', 'Enclosed Cabinet', 'Outdoor Cabinet'];
    if (key == 'patch_panel_type') return <String>['Copper RJ45', 'Fiber Optic LC', 'Fiber Optic SC', 'Keystone Modular'];
    if (key == 'patch_panel_category') return <String>['Cat5e', 'Cat6', 'Cat6A', 'Cat7', 'Single-Mode Fiber', 'Multi-Mode Fiber'];
    if (key == 'firewall_throughput') return <String>['1 Gbps', '2 Gbps', '3 Gbps', '5 Gbps', '10 Gbps', '20 Gbps'];
    if (key == 'firewall_vpn_users') return <String>['10', '25', '50', '100', '250', '500', '1000'];
    if (key == 'firewall_interfaces') return <String>['4', '6', '8', '12', '16', '24'];


    if (key == 'monitor_panel') return <String>['IPS', 'VA', 'TN', 'OLED', 'Mini-LED'];
    if (key == 'monitor_resolution') return <String>['1920×1080 (Full HD)', '2560×1440 (QHD)', '3840×2160 (4K)', '5120×2880 (5K)'];
    if (key == 'monitor_inputs' || key == 'projector_inputs') return <String>['HDMI', 'DisplayPort', 'USB-C', 'VGA', 'DVI', 'Composite'];
    if (key == 'projector_technology') return <String>['LCD', '3LCD', 'DLP', 'LED', 'Laser'];
    if (key == 'switch_managed') return <String>['Managed', 'Unmanaged', 'Smart Managed', 'Layer 2', 'Layer 3'];
    if (key == 'switch_port_speed') return <String>['10/100 Mbps', '1 Gbps', '2.5 Gbps', '10 Gbps', '25 Gbps', '40 Gbps', '100 Gbps'];
    if (key == 'ups_type') return <String>['Offline', 'Line-Interactive', 'Online Double Conversion'];
    if (key == 'phone_type') return <String>['هاتف مكتبي تناظري', 'هاتف IP', 'هاتف لاسلكي DECT'];
    if (key == 'phone_os') return <String>['Android', 'iOS', 'KaiOS', 'نظام خاص'];
    if (key == 'camera_type') return <String>['IP Dome', 'IP Bullet', 'PTZ', 'Analog HD', 'Thermal'];
    if (key == 'operating_system') return <String>['Windows 11 Pro', 'Windows 10 Pro', 'Windows Server', 'Ubuntu', 'Debian', 'macOS', 'Linux'];
    if (key == 'failure_category') return <String>['عطل كهربائي', 'عطل مادي', 'عطل تخزين', 'عطل نظام تشغيل', 'عطل شبكة', 'عطل طباعة', 'تلف مكوّن', 'صيانة وقائية', 'أخرى'];
    if (key == 'currency') return <String>['SYP', 'USD', 'EUR', 'TRY', 'SAR', 'AED'];
    return const <String>[];
  }

  static String catalogKeyForField(
    String fieldKey, {
    String assetType = '',
    String componentType = '',
    String manufacturer = '',
  }) {
    final key = fieldKey.toLowerCase();
    final brandSuffix = manufacturer.trim().isEmpty ? '' : '.' + manufacturer.trim();
    if (key.contains('manufacturer')) return 'manufacturers';
    if (key == 'asset_type') return 'asset_types';
    if (key == 'category') return 'asset_categories';
    if (key == 'component_type') return 'component_types';
    if (key == 'network_type') return 'network_types';
    if (key == 'network_usage_type') return 'network_usage_types';
    if (key == 'cable_type') return 'cable_types';
    if (key == 'part_number') {
      final type = componentType.trim().isEmpty ? 'general' : componentType.trim();
      return 'part_numbers.component.' + type + brandSuffix;
    }
    if (key == 'model') {
      final type = assetType.trim().isEmpty ? 'general' : assetType.trim();
      return 'models.asset.' + type + brandSuffix;
    }
    if (key == 'component_model' || key == 'model_component') {
      final type = componentType.trim().isEmpty ? 'general' : componentType.trim();
      return 'models.component.' + type + brandSuffix;
    }
    if (key.contains('model')) return 'models.' + key + brandSuffix;
    return 'values.' + key;
  }
}
