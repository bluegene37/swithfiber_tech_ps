// Gene - Dec, 19, 2026: wrap TraceletDoctor behind kDebugMode so release builds never reference it
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
// ignore: depend_on_referenced_packages
import 'package:tracelet_doctor/tracelet_doctor.dart';

void openTraceletDoctorIfDebug(BuildContext context) {
  if (!kDebugMode) return;
  TraceletDoctor.show(context);
}
