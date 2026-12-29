// Desktop clipboard attachment paste for text editors (Composer & HiveInput):
// intercepts Ctrl+V / Cmd+V / Shift+Insert and the editor's right-click Paste
// item, attaching copied images or files when present and falling back to
// Flutter's normal text paste otherwise.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../platform.dart' show desktopUsesMeta;

/// True for a single desktop paste key press (Ctrl+V / Cmd+V / Shift+Insert).
/// Repeat events are ignored so holding Ctrl+V never duplicates attachments.
bool isDesktopPasteKeyEvent(KeyEvent event) {
  if (event is! KeyDownEvent) return false;
  final keys = HardwareKeyboard.instance;
  final key = event.logicalKey;
  if (key == LogicalKeyboardKey.keyV) {
    final mod = desktopUsesMeta
        ? keys.isMetaPressed && !keys.isControlPressed
        : keys.isControlPressed && !keys.isMetaPressed;
    return mod && !keys.isAltPressed && !keys.isShiftPressed;
  }
  if (!desktopUsesMeta && key == LogicalKeyboardKey.insert) {
    return keys.isShiftPressed && !keys.isControlPressed && !keys.isAltPressed && !keys.isMetaPressed;
  }
  return false;
}

/// Runs [onPasteAttachment]; if the clipboard held no attachment (returned
/// `false`), falls back to [EditableTextState.pasteText].
Future<void> performDesktopPaste({
  required EditableTextState? editable,
  required Future<bool> Function() onPasteAttachment,
  required SelectionChangedCause cause,
}) async {
  final handled = await onPasteAttachment();
  if (!handled && editable != null && editable.mounted) {
    unawaited(editable.pasteText(cause));
  }
}

/// TextField `contextMenuBuilder` that keeps the standard platform menu while
/// routing Paste through [onPasteAttachment] and showing Paste even when the
/// clipboard holds only an image or files (no plain text).
Widget buildDesktopPasteContextMenu(
  BuildContext context,
  EditableTextState editableTextState, {
  required Future<bool> Function() onPasteAttachment,
  Future<bool> Function()? hasAttachment,
}) => _DesktopPasteContextMenu(
  editableTextState: editableTextState,
  onPasteAttachment: onPasteAttachment,
  hasAttachment: hasAttachment,
);

class _DesktopPasteContextMenu extends StatefulWidget {
  const _DesktopPasteContextMenu({
    required this.editableTextState,
    required this.onPasteAttachment,
    this.hasAttachment,
  });

  final EditableTextState editableTextState;
  final Future<bool> Function() onPasteAttachment;
  final Future<bool> Function()? hasAttachment;

  @override
  State<_DesktopPasteContextMenu> createState() => _DesktopPasteContextMenuState();
}

class _DesktopPasteContextMenuState extends State<_DesktopPasteContextMenu> {
  bool _extraPaste = false;

  @override
  void initState() {
    super.initState();
    final hasPaste = widget.editableTextState.contextMenuButtonItems.any(
      (item) => item.type == ContextMenuButtonType.paste,
    );
    if (!hasPaste && widget.hasAttachment != null) {
      unawaited(_probeAttachment());
    }
  }

  Future<void> _probeAttachment() async {
    final available = await widget.hasAttachment!();
    if (available && mounted) {
      setState(() => _extraPaste = true);
    }
  }

  void _handlePaste() {
    ContextMenuController.removeAny();
    unawaited(
      performDesktopPaste(
        editable: widget.editableTextState,
        onPasteAttachment: widget.onPasteAttachment,
        cause: SelectionChangedCause.toolbar,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.editableTextState.contextMenuButtonItems;
    final items = <ContextMenuButtonItem>[];
    var sawPaste = false;
    for (final item in base) {
      if (item.type == ContextMenuButtonType.paste) {
        sawPaste = true;
        items.add(ContextMenuButtonItem(onPressed: _handlePaste, label: item.label, type: item.type));
      } else {
        items.add(item);
      }
    }
    if (!sawPaste && _extraPaste) {
      final insertAt = items.indexWhere((item) => item.type == ContextMenuButtonType.selectAll);
      final pasteItem = ContextMenuButtonItem(onPressed: _handlePaste, type: ContextMenuButtonType.paste);
      if (insertAt >= 0) {
        items.insert(insertAt, pasteItem);
      } else {
        items.add(pasteItem);
      }
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: widget.editableTextState.contextMenuAnchors,
      buttonItems: items,
    );
  }
}

/// dsh-og: a right-click menu for desktop text fields that works on the field's
/// controller and the system clipboard directly (剪切 / 复制 / 粘贴 / 全选), instead of
/// Flutter's selection toolbar, whose buttons did nothing on Windows. Paste goes
/// through [onPaste] first (images / files), then falls back to plain text.
class DesktopTextContextMenu extends StatefulWidget {
  const DesktopTextContextMenu({
    super.key,
    required this.controller,
    required this.child,
    this.focusNode,
    this.onPaste,
    this.readOnly = false,
    this.enabled = true,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final Future<bool> Function()? onPaste;
  final bool readOnly;
  final bool enabled;
  final Widget child;

  @override
  State<DesktopTextContextMenu> createState() => _DesktopTextContextMenuState();
}

class _DesktopTextContextMenuState extends State<DesktopTextContextMenu> {
  int? _pointer;
  Offset _at = Offset.zero;

  void _down(PointerDownEvent event) {
    _pointer = event.kind == PointerDeviceKind.mouse && event.buttons == kSecondaryMouseButton ? event.pointer : null;
    _at = event.position;
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    final at = _at;
    // After the field has placed its caret / kept its selection for this click.
    Future<void>.delayed(Duration.zero, () => _show(at));
  }

  Future<void> _show(Offset global) async {
    if (!mounted) return;
    ContextMenuController.removeAny();
    final c = widget.controller;
    final text = c.text;
    final sel = c.selection;
    final valid = sel.isValid && sel.end <= text.length;
    final hasSel = valid && !sel.isCollapsed;
    final l = MaterialLocalizations.of(context);
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final p = overlay.globalToLocal(global);
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(p.dx, p.dy, overlay.size.width - p.dx, overlay.size.height - p.dy),
      items: [
        PopupMenuItem(value: 'cut', height: 36, enabled: hasSel && !widget.readOnly, child: Text(l.cutButtonLabel)),
        PopupMenuItem(value: 'copy', height: 36, enabled: hasSel, child: Text(l.copyButtonLabel)),
        PopupMenuItem(value: 'paste', height: 36, enabled: !widget.readOnly, child: Text(l.pasteButtonLabel)),
        PopupMenuItem(value: 'all', height: 36, enabled: text.isNotEmpty, child: Text(l.selectAllButtonLabel)),
      ],
    );
    if (!mounted || choice == null) return;
    widget.focusNode?.requestFocus();
    final start = valid ? sel.start : c.text.length;
    final end = valid ? sel.end : c.text.length;
    switch (choice) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: text.substring(start, end)));
      case 'cut':
        await Clipboard.setData(ClipboardData(text: text.substring(start, end)));
        if (c.text != text) return;
        c.value = TextEditingValue(
          text: text.replaceRange(start, end, ''),
          selection: TextSelection.collapsed(offset: start),
        );
      case 'paste':
        final onPaste = widget.onPaste;
        if (onPaste != null && await onPaste()) return;
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        final insert = data?.text;
        if (insert == null || insert.isEmpty || !mounted) return;
        final now = c.text;
        final s = start.clamp(0, now.length), e = end.clamp(s, now.length);
        c.value = TextEditingValue(
          text: now.replaceRange(s, e, insert),
          selection: TextSelection.collapsed(offset: s + insert.length),
        );
      case 'all':
        c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerCancel: (_) => _pointer = null,
      child: widget.child,
    );
  }
}
