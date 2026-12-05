import 'package:flutter/widgets.dart';

/// Shared motion tokens for FrierenVPN — tuned for silky, unhurried, 60/120fps fluidity.
abstract final class FrierenMotion {
  /// Velvet ease-out curve with generous deceleration tail (no snappy jerk).
  static const Curve easeOutCrisp = Cubic(0.22, 1.0, 0.36, 1.0);

  /// Cinematic focal glide curve (smooth entry, long soft settle).
  static const Curve easeOutExpo = Cubic(0.19, 1.0, 0.22, 1.0);

  /// Symmetric silk S-curve for tab slides, dock pins, and on-screen morphs.
  static const Curve easeInOutMorph = Cubic(0.45, 0.0, 0.15, 1.0);

  /// Smooth deceleration for exits without abrupt disappearance.
  static const Curve easeOutExit = Cubic(0.33, 1.0, 0.68, 1.0);

  /// Smooth physical spring for tactile buttons without brittle bounce.
  static const SpringDescription snappySpring = SpringDescription(
    mass: 1.0,
    stiffness: 320.0,
    damping: 28.0,
  );

  /// Gentle hero settle spring.
  static const SpringDescription gentleSpring = SpringDescription(
    mass: 1.0,
    stiffness: 200.0,
    damping: 24.0,
  );

  static const Duration micro = Duration(milliseconds: 140);
  static const Duration fast = Duration(milliseconds: 280);
  static const Duration standard = Duration(milliseconds: 420);
  static const Duration morph = Duration(milliseconds: 540);
  static const Duration orbital = Duration(milliseconds: 5200);

  /// Returns [duration] when animations are enabled, or [Duration.zero] under Reduced Motion.
  static Duration resolve(BuildContext context, Duration duration) {
    return MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
  }
}
