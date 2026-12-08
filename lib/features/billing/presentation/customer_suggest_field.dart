import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/daos/customers_dao.dart';
import '../../../core/money/paise.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/motion.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/widgets.dart';
import '../../customers/application/customers_providers.dart';

/// The bill's Customer or Phone field with a list of existing customers
/// under it (SPEC §5.2): ↑ ↓ move, Enter picks, Esc closes; tap picks too.
class CustomerSuggestField extends ConsumerStatefulWidget {
  const CustomerSuggestField({
    super.key,
    required this.byPhone,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.onPicked,
    this.hint,
    this.labelColor,
    this.borderColor,
    this.focusNode,
    this.keyboardType,
    this.inputFormatters,
    this.textCapitalization = TextCapitalization.none,
    this.fieldKey,
  });

  /// Phone prefix search when true; otherwise by name.
  final bool byPhone;
  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final ValueChanged<CustomerSuggestion> onPicked;
  final String? hint;
  final Color? labelColor;
  final Color? borderColor;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final TextCapitalization textCapitalization;
  final Key? fieldKey;

  @override
  ConsumerState<CustomerSuggestField> createState() => _CustomerSuggestFieldState();
}

class _CustomerSuggestFieldState extends ConsumerState<CustomerSuggestField> {
  static const _debounce = Duration(milliseconds: 150);

  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  FocusNode? _ownFocus;
  Timer? _timer;

  /// The text the list is for (debounced).
  String _query = '';

  /// Closed by Esc or a pick; reopens on the next keystroke.
  bool _closed = true;
  int _hi = 0;
  double _width = 0;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    _portal.show();
  }

  @override
  void didUpdateWidget(CustomerSuggestField old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _ownFocus)?.removeListener(_onFocus);
      _focus.addListener(_onFocus);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _focus.removeListener(_onFocus);
    _ownFocus?.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (!_focus.hasFocus && !_closed) setState(() => _closed = true);
  }

  void _changed(String v) {
    widget.onChanged(v);
    _timer?.cancel();
    _timer = Timer(_debounce, () {
      if (mounted) {
        setState(() {
          _query = v;
          _closed = false;
          _hi = 0;
        });
      }
    });
  }

  List<CustomerSuggestion> _rows() {
    if (_closed || !_focus.hasFocus) return const [];
    final rows = ref.watch(customerSuggestionsProvider((q: _query, byPhone: widget.byPhone))).value ?? const [];
    // Nothing to offer when the one match is what's already typed.
    final typed = widget.value.trim().toLowerCase();
    if (rows.length == 1 && (widget.byPhone ? rows.single.phone == widget.value.trim() : rows.single.name.toLowerCase() == typed)) {
      return const [];
    }
    return rows;
  }

  void _pick(CustomerSuggestion c) {
    _timer?.cancel();
    setState(() => _closed = true);
    widget.onPicked(c);
  }

  KeyEventResult _onKey(List<CustomerSuggestion> rows, KeyEvent e) {
    if (rows.isEmpty || (e is! KeyDownEvent && e is! KeyRepeatEvent)) return KeyEventResult.ignored;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        setState(() => _hi = (_hi + 1) % rows.length);
      case LogicalKeyboardKey.arrowUp:
        setState(() => _hi = (_hi - 1 + rows.length) % rows.length);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        _pick(rows[_hi.clamp(0, rows.length - 1)]);
      case LogicalKeyboardKey.escape:
        setState(() => _closed = true);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    final open = rows.isNotEmpty;
    final field = Focus(
      onKeyEvent: (_, e) => _onKey(rows, e),
      child: AppTextField(
        fieldKey: widget.fieldKey,
        label: widget.label,
        labelColor: widget.labelColor,
        borderColor: widget.borderColor,
        hint: widget.hint,
        value: widget.value,
        focusNode: _focus,
        keyboardType: widget.keyboardType,
        inputFormatters: widget.inputFormatters,
        textCapitalization: widget.textCapitalization,
        onChanged: _changed,
      ),
    );
    return LayoutBuilder(
      builder: (context, c) {
        _width = c.maxWidth;
        return OverlayPortal(
          controller: _portal,
          overlayChildBuilder: (context) => !open
              ? const SizedBox.shrink()
              : CompositedTransformFollower(
                  link: _link,
                  showWhenUnlinked: false,
                  targetAnchor: Alignment.bottomLeft,
                  offset: const Offset(0, 6),
                  child: Align(
                    alignment: Alignment.topLeft,
                    // Taps on the list count as inside the field, so it keeps
                    // focus (touch would otherwise close the list first).
                    child: TextFieldTapRegion(
                      child: SizedBox(
                        width: _width,
                        child: _List(rows: rows, hi: _hi.clamp(0, rows.length - 1), onPick: _pick, onHover: (i) => setState(() => _hi = i)),
                      ),
                    ),
                  ),
                ),
          child: CompositedTransformTarget(link: _link, child: field),
        );
      },
    );
  }
}

class _List extends StatelessWidget {
  const _List({required this.rows, required this.hi, required this.onPick, required this.onHover});

  final List<CustomerSuggestion> rows;
  final int hi;
  final ValueChanged<CustomerSuggestion> onPick;
  final ValueChanged<int> onHover;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: context.motion(AppMotion.dropdown),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, AppMotion.dropdownDy * (1 - t)), child: child),
      ),
      child: DecoratedBox(
        decoration: const BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(12)), boxShadow: [AppShadows.dropdown]),
        child: Material(
          color: AppColors.surface,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)), side: BorderSide(color: AppColors.border)),
          clipBehavior: Clip.antiAlias,
          child: Semantics(
            container: true,
            label: 'Existing customers',
            child: Column(
              key: const ValueKey('customer-suggestions'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, c) in rows.indexed)
                  MouseRegion(
                    onEnter: (_) => onHover(i),
                    child: Semantics(
                      selected: i == hi,
                      button: true,
                      label: 'Pick ${c.name}${c.phone.isEmpty ? '' : ', ${c.phone}'}',
                      excludeSemantics: true,
                      child: InkWell(
                        key: ValueKey('customer-suggestion-${c.id}'),
                        onTap: () => onPick(c),
                        child: Container(
                          color: i == hi ? p.accentSoft : AppColors.transparent,
                          constraints: const BoxConstraints(minHeight: AppSizes.controlMin),
                          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: Text(c.name, style: AppType.smallStrong, overflow: TextOverflow.ellipsis)),
                                  if (c.phone.isNotEmpty) ...[
                                    const SizedBox(width: AppSpace.sm),
                                    Text(c.phone, style: AppType.mono.copyWith(color: AppColors.body)),
                                  ],
                                ],
                              ),
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(text: 'Patient no. ${c.patientNo.isEmpty ? '—' : c.patientNo}'),
                                    if (c.dues > 0)
                                      TextSpan(
                                        text: ' · owes ${formatInr(Paise(c.dues))}',
                                        style: TextStyle(color: StatusTone.warning.colors.fg),
                                      ),
                                  ],
                                ),
                                style: AppType.caption,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
