import 'package:flutter/material.dart';

/// A page route with no animation at all: the new screen appears (and the old one goes away) immediately,
/// so the previous screen never shows through while changing screens.
class InstantRoute<T> extends MaterialPageRoute<T> {
  InstantRoute({required super.builder, super.settings, super.fullscreenDialog});
  @override
  Duration get transitionDuration => Duration.zero;
  @override
  Duration get reverseTransitionDuration => Duration.zero;
  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) => child;
}
