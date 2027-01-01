import 'package:flutter/material.dart';

class ManualDropTarget extends StatefulWidget {
  const ManualDropTarget({
    super.key,
    required this.itemKey,
    required this.onDrop,
    required this.child,
  });

  final String itemKey;
  final void Function(String source, bool after) onDrop;
  final Widget child;

  @override
  State<ManualDropTarget> createState() => _ManualDropTargetState();
}

class _ManualDropTargetState extends State<ManualDropTarget> {
  bool after = false;

  void _updateSide(Offset globalPosition) {
    final box = context.findRenderObject();
    if (box is! RenderBox) return;
    final next = box.globalToLocal(globalPosition).dy >= box.size.height / 2;
    if (next != after) setState(() => after = next);
  }

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (details) => details.data != widget.itemKey,
    onMove: (details) => _updateSide(details.offset),
    onAcceptWithDetails: (details) {
      _updateSide(details.offset);
      widget.onDrop(details.data, after);
    },
    builder: (context, candidates, rejected) => Stack(
      children: [
        widget.child,
        if (candidates.isNotEmpty)
          Positioned(
            left: 4,
            right: 4,
            top: after ? null : 0,
            bottom: after ? 0 : null,
            child: Container(
              height: 3,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
      ],
    ),
  );
}
