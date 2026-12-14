import 'package:flutter/material.dart';

import 'subject_widgets.dart';

/// Shows a SnackBar safely when [context] is still mounted.
void showSnackMessage(
  BuildContext context,
  Object message, {
  SnackBarAction? action,
  bool clearPrevious = true,
}) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  if (clearPrevious) messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(content: Text(message.toString()), action: action),
  );
}

/// Pushes a standard [MaterialPageRoute] onto the nearest [Navigator].
Future<T?> pushPage<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute<T>(builder: (_) => page));

/// Computes the global anchor rectangle for system share sheets (iPad / desktop).
Rect? sharePositionOriginOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  return box == null ? null : box.localToGlobal(Offset.zero) & box.size;
}

/// Standard rounded modal bottom sheet with drag handle and safe area.
Future<T?> showAppModalSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double maxWidth = 640,
  double topRadius = 28,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  constraints: BoxConstraints(maxWidth: maxWidth),
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(topRadius)),
  ),
  builder: builder,
);

/// Standard two-button confirmation dialog.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  String? content,
  Widget? body,
  String cancelLabel = '取消',
  String confirmLabel = '确定',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return AlertDialog(
        title: Text(title),
        content: body ?? (content == null ? null : Text(content)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(cancelLabel),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

/// Standard single-field text input dialog with safe delayed controller disposal.
Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  String initialValue = '',
  String? hintText,
  String? labelText,
  String? helperText,
  String cancelLabel = '取消',
  String confirmLabel = '确定',
  int? maxLength,
  int? minLines,
  int maxLines = 1,
  bool trim = true,
  InputBorder? border,
}) async {
  final controller = TextEditingController(text: initialValue);
  String valueOf(String raw) => trim ? raw.trim() : raw;
  final result = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLength: maxLength,
        minLines: minLines,
        maxLines: maxLines,
        decoration: InputDecoration(
          hintText: hintText,
          labelText: labelText,
          helperText: helperText,
          border: border,
        ),
        onSubmitted: maxLines == 1
            ? (value) => Navigator.pop(context, valueOf(value))
            : null,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, valueOf(controller.text)),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  // The dialog route may still animate out after its result completes.
  Future<void>.delayed(const Duration(seconds: 1), controller.dispose);
  return result;
}

/// Rounded informational or error callout banner used in forms and flows.
class AppNoticeBanner extends StatelessWidget {
  const AppNoticeBanner(
    this.message, {
    super.key,
    this.error = false,
    this.margin = const EdgeInsets.only(bottom: 12),
    this.padding = const EdgeInsets.all(12),
    this.borderRadius = 12,
  });

  final String message;
  final bool error;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: error ? scheme.errorContainer : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Text(
        message,
        style: TextStyle(color: error ? scheme.onErrorContainer : null),
      ),
    );
  }
}

/// Pull-to-refresh compatible centered spinner.
class ScrollableLoadingView extends StatelessWidget {
  const ScrollableLoadingView({super.key, this.topSpacing = 120});
  final double topSpacing;

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    children: [
      SizedBox(height: topSpacing),
      const Center(child: CircularProgressIndicator()),
    ],
  );
}

/// Pull-to-refresh compatible error view with retry button.
class ScrollableErrorView extends StatelessWidget {
  const ScrollableErrorView({
    super.key,
    required this.title,
    required this.message,
    required this.onRetry,
    this.icon = Icons.error_outline_rounded,
    this.retryLabel = '重试',
    this.padding = const EdgeInsets.all(24),
  });

  final IconData icon;
  final String title;
  final String message;
  final VoidCallback onRetry;
  final String retryLabel;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: padding,
    children: [
      EmptyState(icon: icon, title: title, message: message),
      const SizedBox(height: 16),
      Center(
        child: FilledButton(onPressed: onRetry, child: Text(retryLabel)),
      ),
    ],
  );
}
