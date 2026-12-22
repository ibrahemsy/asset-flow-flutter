import 'package:flutter/material.dart';

import '../services/local_field_catalog_service.dart';

/// Searchable suggestion field that also accepts values not present in a list.
/// The typed value is saved by the owning form only after that form succeeds.
class CatalogAutocompleteField extends StatefulWidget {
  const CatalogAutocompleteField({
    super.key,
    required this.controller,
    required this.catalogKey,
    required this.suggestions,
    required this.decoration,
    this.keyboardType,
    this.textInputAction = TextInputAction.next,
    this.maxLines = 1,
    this.minLines,
    this.validator,
    this.onChanged,
    this.enabled = true,
    this.maxOptions = 100,
  });

  final TextEditingController controller;
  final String catalogKey;
  final List<String> suggestions;
  final InputDecoration decoration;
  final TextInputType? keyboardType;
  final TextInputAction textInputAction;
  final int maxLines;
  final int? minLines;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;
  final bool enabled;
  final int maxOptions;

  @override
  State<CatalogAutocompleteField> createState() => _CatalogAutocompleteFieldState();
}

class _CatalogAutocompleteFieldState extends State<CatalogAutocompleteField> {
  final LocalFieldCatalogService _catalog = LocalFieldCatalogService();
  List<String> _savedValues = const <String>[];
  bool _showAllSuggestions = false;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
    _loadSavedValues();
  }

  @override
  void didUpdateWidget(covariant CatalogAutocompleteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.catalogKey != widget.catalogKey) _loadSavedValues();
  }

  Future<void> _loadSavedValues() async {
    try {
      final values = await _catalog.values(widget.catalogKey);
      if (mounted) setState(() => _savedValues = values);
    } catch (_) {
      // The field remains usable with its built-in suggestions.
    }
  }

  List<String> get _knownValues {
    final values = <String>[];
    final seen = <String>{};
    for (final value in [...widget.suggestions, ..._savedValues]) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed.toLowerCase())) values.add(trimmed);
    }
    return values;
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _focusNode,
      displayStringForOption: (option) => option,
      optionsBuilder: (value) {
        final query = value.text.trim().toLowerCase();
        final known = _knownValues;
        if (_showAllSuggestions) return known.take(widget.maxOptions);
        final matches = query.isEmpty
            ? known
            : known.where((item) => item.toLowerCase().contains(query)).toList();
        final results = <String>[...matches];
        if (query.isNotEmpty && !known.any((item) => item.toLowerCase() == query)) {
          results.insert(0, value.text.trim());
        }
        return results.take(widget.maxOptions);
      },
      onSelected: (selection) {
        _showAllSuggestions = false;
        widget.controller.text = selection;
        widget.onChanged?.call(selection);
      },
      fieldViewBuilder: (context, textController, focusNode, onFieldSubmitted) {
        return TextFormField(
          controller: textController,
          focusNode: focusNode,
          enabled: widget.enabled,
          keyboardType: widget.keyboardType,
          textInputAction: widget.textInputAction,
          maxLines: widget.maxLines,
          minLines: widget.minLines,
          decoration: widget.decoration.copyWith(
            suffixIcon: widget.enabled
                ? (widget.decoration.suffixIcon ?? IconButton(
                    tooltip: 'عرض القيم المقترحة أو كتابة قيمة جديدة',
                    icon: const Icon(Icons.arrow_drop_down_circle_outlined, size: 19),
                    onPressed: () {
                      setState(() => _showAllSuggestions = true);
                      _focusNode.unfocus();
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _focusNode.requestFocus();
                      });
                    },
                  ))
                : widget.decoration.suffixIcon,
          ),
          validator: widget.validator,
          onChanged: (value) {
            _showAllSuggestions = false;
            widget.onChanged?.call(value);
          },
          onFieldSubmitted: (_) => onFieldSubmitted(),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final known = _knownValues.map((value) => value.toLowerCase()).toSet();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(8),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260, maxWidth: 420),
              child: ListView(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                children: [
                  for (final option in options)
                    ListTile(
                      dense: true,
                      title: Text(option, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: known.contains(option.toLowerCase()) ? null : const Text('استخدام القيمة الجديدة التي كتبتها'),
                      leading: Icon(known.contains(option.toLowerCase()) ? Icons.list_alt : Icons.add_circle_outline, size: 18),
                      onTap: () => onSelected(option),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
