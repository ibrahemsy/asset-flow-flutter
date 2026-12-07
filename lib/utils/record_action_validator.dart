/// Restricts persisted change requests to the actions the application creates.
/// Keeping the collection/action pair explicit prevents a malformed or edited
/// request from turning an unrelated action into a delete or arbitrary write.
bool isSupportedRecordAction(String collection, String actionType) {
  const supported = <String, Set<String>>{
    'devices': {'add_device', 'delete_device'},
    'custody_cards': {'add_custody', 'delete_custody'},
    'movements': {'add_movement', 'delete_movement'},
    'maintenance_tickets': {'add_ticket', 'delete_ticket'},
    'phone_directory': {'add_phone', 'delete_phone'},
    'telecom_networks': {'add_network', 'delete_network'},
    'network_switches': {'save_network_switch', 'delete_network_switch'},
  };
  return supported[collection]?.contains(actionType) ?? false;
}
