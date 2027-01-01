import 'package:flutter/material.dart';

class FlipMotionScope {
  final Map<String, Offset> _positions = {};
  int epoch = 0;

  void captureBeforeReorder() {
    epoch++;
  }

  void record(String itemKey, Offset globalOrigin) {
    _positions[itemKey] = globalOrigin;
  }

  Offset? previousPosition(String itemKey) => _positions[itemKey];
}

class FlipGridMotionItem extends StatefulWidget {
  const FlipGridMotionItem({
    super.key,
    required this.scope,
    required this.itemKey,
    required this.enabled,
    required this.child,
  });

  final FlipMotionScope scope;
  final String itemKey;
  final bool enabled;
  final Widget child;

  @override
  State<FlipGridMotionItem> createState() => _FlipGridMotionItemState();
}

class _FlipGridMotionItemState extends State<FlipGridMotionItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  Offset _startDelta = Offset.zero;
  int _lastSeenEpoch = 0;

  @override
  void initState() {
    super.initState();
    _lastSeenEpoch = widget.scope.epoch;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureAndAnimate(false));
  }

  @override
  void didUpdateWidget(covariant FlipGridMotionItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      if (_controller.isAnimating) _controller.stop();
      _startDelta = Offset.zero;
      _lastSeenEpoch = widget.scope.epoch;
      return;
    }
    if (widget.scope.epoch != _lastSeenEpoch ||
        widget.itemKey != oldWidget.itemKey) {
      final shouldAnimate = widget.scope.epoch != _lastSeenEpoch;
      _lastSeenEpoch = widget.scope.epoch;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _measureAndAnimate(shouldAnimate),
      );
    } else {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _measureAndAnimate(false),
      );
    }
  }

  void _measureAndAnimate(bool animateIfMoved) {
    if (!mounted) return;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final currentOrigin = renderObject.localToGlobal(Offset.zero);
    final previousOrigin = widget.scope.previousPosition(widget.itemKey);
    widget.scope.record(widget.itemKey, currentOrigin);
    if (!animateIfMoved || !widget.enabled || previousOrigin == null) return;
    final delta = previousOrigin - currentOrigin;
    if (delta.distance < 2.0 || delta.distance > 1600.0) return;
    setState(() {
      _startDelta = delta;
    });
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _startDelta == Offset.zero) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(_controller.value);
        final offset = Offset.lerp(_startDelta, Offset.zero, t) ?? Offset.zero;
        if (_controller.isCompleted) return child!;
        return Transform.translate(offset: offset, child: child);
      },
    );
  }
}
