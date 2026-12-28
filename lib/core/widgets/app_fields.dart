import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_colors.dart';
import '../constants/app_spacing.dart';
import '../constants/app_text_styles.dart';
import '../utils/money.dart';
import 'amount_text.dart';
import 'app_row.dart';

/// Space between two fields of a form.
const fieldGap = SizedBox(height: 14);

/// Two short fields on one line; with large text they stack.
class FieldPair extends StatelessWidget {
  final Widget first;
  final Widget second;
  const FieldPair(this.first, this.second, {super.key});

  @override
  Widget build(BuildContext context) => isLargeText(context)
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [first, fieldGap, second])
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Expanded(child: first), const SizedBox(width: 12), Expanded(child: second)],
        );
}

/// Puts Indian commas into an amount while it is typed. The cursor stays after
/// the same digit.
class AmountFormatter extends TextInputFormatter {
  const AmountFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = groupTyped(newValue.text);
    if (text == newValue.text) return newValue;
    bool keeps(String c) => '0123456789.-'.contains(c);
    int count(String s) => s.split('').where(keeps).length;
    final cursor = newValue.selection.end;
    final typed = cursor < 0 ? newValue.text : newValue.text.substring(0, cursor);
    // Leading zeros that were dropped no longer count.
    final before = count(typed) - (count(newValue.text) - count(text));
    var at = 0;
    for (var seen = 0; at < text.length && seen < before; at++) {
      if (keeps(text[at])) seen++;
    }
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: at));
  }
}

/// A label that stays visible above [child].
class LabeledField extends StatelessWidget {
  final String label;
  final bool optional;
  final Widget child;

  /// Merge the label into the field, so a screen reader says both. Not for
  /// groups of separate controls.
  final bool merge;
  const LabeledField({super.key, required this.label, required this.child, this.optional = false, this.merge = false});

  @override
  Widget build(BuildContext context) {
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(optional ? '$label (optional)' : label, style: AppTextStyles.labelMedium),
        const SizedBox(height: 4),
        child,
      ],
    );
    return merge ? MergeSemantics(child: column) : column;
  }
}

class AppTextField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? helper;
  final String? error;
  final bool optional;
  final bool autofocus;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextCapitalization capitalization;
  final List<TextInputFormatter>? formatters;
  final int maxLines;
  final int? maxLength;
  final String? prefix;
  final String? suffix;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;

  const AppTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.helper,
    this.error,
    this.optional = false,
    this.autofocus = false,
    this.keyboardType,
    this.textInputAction,
    this.capitalization = TextCapitalization.none,
    this.formatters,
    this.maxLines = 1,
    this.maxLength,
    this.prefix,
    this.suffix,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
  });

  /// Rupees. Commas are fine; text that is not an amount is refused on save
  /// with a message, never dropped or read as 0.
  const AppTextField.amount({
    super.key,
    required this.label,
    required this.controller,
    this.hint = '0',
    this.helper,
    this.error,
    this.optional = false,
    this.autofocus = false,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
  })  : keyboardType = const TextInputType.numberWithOptions(decimal: true),
        capitalization = TextCapitalization.none,
        formatters = const [AmountFormatter()],
        maxLines = 1,
        maxLength = null,
        prefix = '₹ ',
        suffix = null;

  @override
  Widget build(BuildContext context) => LabeledField(
        label: label,
        optional: optional,
        merge: true,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          autofocus: autofocus,
          keyboardType: keyboardType,
          textInputAction: textInputAction ?? (maxLines == 1 ? TextInputAction.next : null),
          textCapitalization: capitalization,
          inputFormatters: formatters,
          minLines: 1,
          maxLines: maxLines,
          maxLength: maxLength,
          style: AppTextStyles.bodyMedium,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          // Keeps the field and its message clear of the sheet's footer.
          // With the line under the field in view as well.
          scrollPadding: EdgeInsets.all(helper == null && error == null ? 32 : 52),
          decoration: InputDecoration(
            hintText: hint,
            helper: error == null && helper != null
                ? PrivateText(helper!, style: AppTextStyles.caption)
                : null,
            errorMaxLines: 3,
            errorText: error,
            counterText: '',
            prefixText: prefix,
            suffixText: suffix,
          ),
        ),
      );
}

/// The main amount of a form: large, with a line under it instead of a box.
class AmountField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? error;
  final String? helper;
  final bool autofocus;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  const AmountField({
    super.key,
    required this.controller,
    this.label = 'Amount in rupees',
    this.error,
    this.helper,
    this.autofocus = false,
    this.focusNode,
    this.onChanged,
  });

  static UnderlineInputBorder _line(Color color, [double width = 1]) =>
      UnderlineInputBorder(borderSide: BorderSide(color: color, width: width));

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          label: label,
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            autofocus: autofocus,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.next,
            inputFormatters: const [AmountFormatter()],
            style: AppTextStyles.balanceLarge,
            onChanged: onChanged,
            decoration: InputDecoration(
              filled: false,
              prefixText: '₹ ',
              prefixStyle: AppTextStyles.balanceLarge,
              hintText: '0',
              hintStyle: AppTextStyles.balanceLarge.copyWith(color: AppColors.textSecondary),
              errorText: error,
              helperText: helper,
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
              border: _line(AppColors.borderLight),
              enabledBorder: _line(AppColors.borderLight),
              focusedBorder: _line(AppColors.linkText, 2),
              errorBorder: _line(AppColors.expenseRed),
              focusedErrorBorder: _line(AppColors.expenseRed, 2),
            ),
          ),
        ),
      );
}

/// "More details" with an arrow.
class MoreDetails extends StatelessWidget {
  final bool open;
  final VoidCallback onTap;
  const MoreDetails({super.key, required this.open, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        expanded: open,
        label: 'More details',
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Text('More details', style: AppTextStyles.buttonText.copyWith(color: AppColors.linkText)),
                const SizedBox(width: 4),
                Icon(open ? Icons.expand_less_outlined : Icons.expand_more_outlined, size: 18, color: AppColors.linkText),
              ],
            ),
          ),
        ),
      );
}

/// Looks like a field; tapping it opens a list or a calendar.
class SelectField extends StatelessWidget {
  final String label;
  final String? value;
  final String placeholder;
  final bool optional;
  final Widget? leading;
  final IconData icon;
  final String? error;
  final VoidCallback onTap;

  /// Shows a clear button instead of [icon] while there is a value.
  final VoidCallback? onClear;

  const SelectField({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.placeholder = 'Choose',
    this.optional = false,
    this.leading,
    this.icon = Icons.expand_more_outlined,
    this.error,
    this.onClear,
  });

  const SelectField.date({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.placeholder = 'Choose a date',
    this.optional = false,
    this.error,
    this.onClear,
  })  : leading = null,
        icon = Icons.calendar_today_outlined;

  @override
  Widget build(BuildContext context) {
    final clear = value != null && onClear != null;
    return LabeledField(
      label: label,
      optional: optional,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: AppColors.cardSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppSpacing.fieldRadius),
              side: BorderSide(color: error == null ? AppColors.fieldBorder : AppColors.expenseRed),
            ),
            clipBehavior: Clip.antiAlias,
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    button: true,
                    label: '$label, ${value ?? placeholder}',
                    excludeSemantics: true,
                    onTap: onTap,
                    child: InkWell(
                      onTap: onTap,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          child: Row(
                            children: [
                              if (leading != null) ...[leading!, const SizedBox(width: 10)],
                              Expanded(
                                child: Text(
                                  value ?? placeholder,
                                  style: value == null ? AppTextStyles.bodySecondary : AppTextStyles.bodyMedium,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (!clear) ...[
                                const SizedBox(width: 8),
                                Icon(icon, size: 18, color: AppColors.textSecondary),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (clear)
                  IconButton(
                    tooltip: 'Clear $label',
                    icon: const Icon(Icons.close_outlined, size: 18, color: AppColors.textSecondary),
                    onPressed: onClear,
                  ),
              ],
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Text(error!, style: AppTextStyles.caption.copyWith(color: AppColors.expenseRed)),
            ),
        ],
      ),
    );
  }
}

/// Title, caption and a switch; the whole row toggles it.
class SwitchRow extends StatelessWidget {
  final String title;
  final String? caption;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? leading;
  final double horizontalPadding;
  const SwitchRow({
    super.key,
    required this.title,
    this.caption,
    required this.value,
    required this.onChanged,
    this.leading,
    this.horizontalPadding = 0,
  });

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: InkWell(
          onTap: onChanged == null ? null : () => onChanged!(!value),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: 6),
              child: Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: AppSpacing.gap)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title, style: AppTextStyles.h3),
                        if (caption != null) Text(caption!, style: AppTextStyles.caption),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Switch(value: value, onChanged: onChanged),
                ],
              ),
            ),
          ),
        ),
      );
}

/// Red text above a form's save button, for what is not tied to one field.
class FormError extends StatelessWidget {
  final String text;
  const FormError(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AppColors.dangerBg, borderRadius: BorderRadius.circular(12)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.error_outline_outlined, size: 16, color: AppColors.expenseRed),
              const SizedBox(width: 8),
              Expanded(child: Text(text, style: AppTextStyles.label.copyWith(color: AppColors.expenseRed))),
            ],
          ),
        ),
      );
}
