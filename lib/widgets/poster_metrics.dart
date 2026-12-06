import 'package:flutter/widgets.dart';

/// عرض البوستر حسب حجم الشاشة: موبايل / تابلت / تلفزيون
double posterWidth(BuildContext context) {
  final w = MediaQuery.of(context).size.width;
  if (w >= 1000) return 180;
  if (w >= 600) return 150;
  return 130;
}

double posterHeight(BuildContext context) => posterWidth(context) * 1.5;

/// ارتفاع صف البوسترات كاملاً (بوستر + اسم + سنة + هوامش)
double posterRowHeight(BuildContext context) => posterHeight(context) + 76;
