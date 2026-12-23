import 'package:material_ui/material_ui.dart';

/// Option displayed inside [showAppPickerSheet].
class AppPickerOption<T> {
  const AppPickerOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.leading,
  });

  final T value;
  final String label;
  final String? subtitle;
  final Widget? leading;
}

/// Shows a rounded, scrollbar-free modal bottom sheet picker matching Activity's filter sheets.
/// Returns the selected [AppPickerOption], or `null` if the sheet was dismissed.
Future<AppPickerOption<T>?> showAppPickerSheet<T>({
  required BuildContext context,
  required String title,
  required List<AppPickerOption<T>> options,
  required T? selectedValue,
}) {
  return showModalBottomSheet<AppPickerOption<T>>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final scheme = theme.colorScheme;
      final isDark = theme.brightness == Brightness.dark;
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.65;

      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(title, style: theme.textTheme.titleLarge),
            ),
            Flexible(
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  sheetContext,
                ).copyWith(scrollbars: false),
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 20),
                  itemCount: options.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 2),
                  itemBuilder: (context, index) {
                    final option = options[index];
                    final selected = option.value == selectedValue;
                    return Material(
                      color: selected
                          ? scheme.primary.withValues(
                              alpha: isDark ? 0.18 : 0.12,
                            )
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => Navigator.of(sheetContext).pop(option),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              if (option.leading != null) ...[
                                option.leading!,
                                const SizedBox(width: 12),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      option.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyLarge
                                          ?.copyWith(
                                            fontWeight: selected
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                            color: selected
                                                ? scheme.primary
                                                : scheme.onSurface,
                                          ),
                                    ),
                                    if (option.subtitle != null &&
                                        option.subtitle!.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        option.subtitle!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (selected) ...[
                                const SizedBox(width: 8),
                                Icon(
                                  Icons.check_rounded,
                                  size: 20,
                                  color: scheme.primary,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Always-visible currency prefix for borderless filled LKR amount inputs.
class AppCurrencyPrefix extends StatelessWidget {
  const AppCurrencyPrefix({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 6),
      child: Text(
        'Rs.',
        style: theme.textTheme.bodyLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// Crisp section label rendered cleanly above borderless filled inputs/pickers.
class AppFieldLabel extends StatelessWidget {
  const AppFieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Tactile filled picker button that opens [showAppPickerSheet].
class AppPickerField<T> extends StatelessWidget {
  const AppPickerField({
    super.key,
    required this.sheetTitle,
    required this.value,
    required this.options,
    required this.onChanged,
    this.label,
    this.placeholder = 'Select',
    this.filled = true,
    this.padding,
  });

  final String sheetTitle;
  final T? value;
  final List<AppPickerOption<T>> options;
  final ValueChanged<T> onChanged;
  final String? label;
  final String placeholder;
  final bool filled;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    AppPickerOption<T>? current;
    for (final opt in options) {
      if (opt.value == value) {
        current = opt;
        break;
      }
    }

    final trigger = Material(
      color: filled ? scheme.surfaceContainerHigh : Colors.transparent,
      borderRadius: filled ? BorderRadius.circular(14) : BorderRadius.zero,
      child: InkWell(
        borderRadius: filled ? BorderRadius.circular(14) : BorderRadius.zero,
        onTap: () async {
          final picked = await showAppPickerSheet<T>(
            context: context,
            title: sheetTitle,
            options: options,
            selectedValue: value,
          );
          if (picked != null) {
            onChanged(picked.value);
          }
        },
        child: Padding(
          padding:
              padding ??
              EdgeInsets.symmetric(
                horizontal: 16,
                vertical: current?.leading != null ? 13 : 15,
              ),
          child: Row(
            children: [
              if (current?.leading != null) ...[
                current!.leading!,
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(
                  current?.label ?? placeholder,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: current == null
                        ? scheme.onSurfaceVariant
                        : scheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 22,
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 22,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (label == null) return trigger;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppFieldLabel(label!),
        trigger,
      ],
    );
  }
}

/// Option for [AppSegmentedControl].
class AppSegmentOption<T> {
  const AppSegmentOption({
    required this.value,
    required this.label,
    this.icon,
    this.selectedColor,
  });

  final T value;
  final String label;
  final IconData? icon;
  final Color? selectedColor;
}

/// Soft inset pill segmented control matching the Plan tab switcher.
class AppSegmentedControl<T> extends StatelessWidget {
  const AppSegmentedControl({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final List<AppSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          for (final opt in options)
            Expanded(
              child: _SegmentTile<T>(
                option: opt,
                isSelected: opt.value == selected,
                isDark: isDark,
                onTap: () => onSelected(opt.value),
              ),
            ),
        ],
      ),
    );
  }
}

class _SegmentTile<T> extends StatelessWidget {
  const _SegmentTile({
    required this.option,
    required this.isSelected,
    required this.isDark,
    required this.onTap,
  });

  final AppSegmentOption<T> option;
  final bool isSelected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = option.selectedColor ?? scheme.primary;
    final bg = isSelected
        ? (option.selectedColor != null
              ? accent.withValues(alpha: isDark ? 0.22 : 0.14)
              : scheme.surface)
        : Colors.transparent;

    return Semantics(
      button: true,
      selected: isSelected,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        elevation:
            isSelected && !isDark && option.selectedColor == null ? 1 : 0,
        shadowColor: Colors.black.withValues(alpha: 0.06),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 42),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            alignment: Alignment.center,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (option.icon != null) ...[
                    Icon(
                      option.icon,
                      size: 16,
                      color: isSelected ? accent : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    option.label,
                    maxLines: 1,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: 14,
                      fontWeight:
                          isSelected ? FontWeight.w700 : FontWeight.w500,
                      color: isSelected ? accent : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Cohesive empty-state card used across secondary and list views.
class AppEmptyCard extends StatelessWidget {
  const AppEmptyCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: isDark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(icon, size: 24, color: scheme.primary),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
