import 'package:flutter/material.dart';

class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 140});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Image.asset(
      'assets/branding/city_shield.png',
      fit: BoxFit.contain,
      semanticLabel: 'SafeCity city safety shield',
    ),
  );
}
