import 'package:flutter/material.dart';

/// The PrimeBook mark and the RoboKorda logo, bundled with prime_core so every Prime
/// app shows the same brand and nothing needs the internet to draw it.
class PrimeMark extends StatelessWidget {
  const PrimeMark({super.key, this.size = 72});
  final double size;

  @override
  Widget build(BuildContext context) =>
      Image.asset('assets/brand/primebook.png', package: 'prime_core', width: size, height: size, semanticLabel: 'PrimeBook');
}

class RoboKordaLogo extends StatelessWidget {
  const RoboKordaLogo({super.key, this.width = 96});
  final double width;

  @override
  Widget build(BuildContext context) =>
      Image.asset('assets/brand/robokorda.jpg', package: 'prime_core', width: width, semanticLabel: 'RoboKorda');
}

/// App name over the PrimeBook mark, for sign-in screens.
class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key, required this.appName, this.blurb});
  final String appName;
  final String? blurb;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(children: [
      const PrimeMark(size: 84),
      const SizedBox(height: 14),
      Text(appName, textAlign: TextAlign.center, style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
      if (blurb != null) ...[const SizedBox(height: 8), Text(blurb!, textAlign: TextAlign.center)],
    ]);
  }
}

/// "A RoboKorda product" footer.
class BrandFooter extends StatelessWidget {
  const BrandFooter({super.key});

  @override
  Widget build(BuildContext context) => Column(children: [
        const RoboKordaLogo(width: 72),
        const SizedBox(height: 4),
        Text('PrimeSecure by RoboKorda', style: Theme.of(context).textTheme.bodySmall),
      ]);
}
