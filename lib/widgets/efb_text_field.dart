import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../core/ui_text.dart';

class EfbTextField extends StatefulWidget {
  final String label;
  final String initialValue;
  final Function(String) onChanged;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final String? placeholder;
  final bool readOnly;

  /// When false, skips the label row above the field and uses [label] as
  /// the field's hint text instead -- for fields where the label reads
  /// fine as a placeholder and the extra row isn't worth the vertical
  /// space (e.g. an optional, rarely-filled field).
  final bool showLabel;

  /// Optional unit badge rendered inside the right edge of the field
  /// (e.g. 'NM', 'FL', 'KG', '%').
  final String? unitTag;

  const EfbTextField({
    super.key,
    required this.label,
    required this.initialValue,
    required this.onChanged,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.placeholder,
    this.readOnly = false,
    this.showLabel = true,
    this.unitTag,
  });

  @override
  State<EfbTextField> createState() => _EfbTextFieldState();
}

class _EfbTextFieldState extends State<EfbTextField> {
  late TextEditingController _controller;
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _focus.addListener(_onFocusChange);
  }

  /// Once the user leaves the field, show the value the app actually
  /// uses (e.g. a snapped FL, or 0 for a cleared box).
  void _onFocusChange() {
    if (!_focus.hasFocus && _controller.text != widget.initialValue) {
      _controller.text = widget.initialValue;
    }
  }

  @override
  void didUpdateWidget(EfbTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != oldWidget.initialValue &&
        widget.initialValue != _controller.text) {
      // Never rewrite the text under the user's cursor: clearing a number
      // box used to inject "0" in front of the caret, so typing 3000 gave
      // 30000. The field resyncs on blur instead.
      if (_focus.hasFocus) return;
      if (widget.keyboardType == TextInputType.number) {
        final currentVal = double.tryParse(_controller.text);
        final newVal = double.tryParse(widget.initialValue);
        if (currentVal != null && newVal != null && currentVal == newVal) {
          return;
        }
      }

      final selection = _controller.selection;
      _controller.text = widget.initialValue;
      try {
        _controller.selection = selection;
      } catch (_) {
        _controller.selection = TextSelection.fromPosition(
          TextPosition(offset: _controller.text.length),
        );
      }
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showLabel) ...[
          Text(
            widget.label,
            style: uiText(
              context,
              color: colors.textSecondary,
              size: 11,
              weight: FontWeight.bold,
              letterSpacing: 0.5,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
        ],
        Container(
          decoration: BoxDecoration(
            color: colors.inputBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: colors.dividerStrong.withValues(alpha: 0.8),
              width: 1.2,
            ),
          ),
          child: TextField(
            controller: _controller,
            focusNode: _focus,
            onChanged: widget.onChanged,
            keyboardType: widget.keyboardType,
            textCapitalization: widget.textCapitalization,
            readOnly: widget.readOnly,
            cursorColor: colors.accent,
            style: uiText(
              context,
              color: colors.textPrimary,
              weight: FontWeight.bold,
              size: 15,
            ),
            decoration: InputDecoration(
              hintText:
                  widget.placeholder ??
                  (widget.showLabel ? null : widget.label),
              hintStyle: uiText(context, color: colors.textDim, size: 14),
              border: InputBorder.none,
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: BorderSide(color: colors.accent, width: 1.5),
              ),
              contentPadding: EdgeInsets.fromLTRB(
                14,
                11,
                widget.unitTag != null ? 8 : 14,
                11,
              ),
              isDense: true,
              suffixIcon: widget.unitTag == null
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(right: 11),
                      child: Text(
                        widget.unitTag!,
                        style: uiText(
                          context,
                          size: 10,
                          weight: FontWeight.w700,
                          color: colors.textDim,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
              suffixIconConstraints: const BoxConstraints(
                minWidth: 0,
                minHeight: 0,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
