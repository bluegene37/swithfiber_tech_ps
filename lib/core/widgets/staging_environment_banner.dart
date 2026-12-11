// Gene - Dec, 11, 2026: persistent top strip shown across the app when connected to staging
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../theme/app_text.dart';
import '../theme/app_theme.dart';
import '../utils/app_environment.dart';

/// Top environment strip rendered above all routes when the app is pointing
/// at a non-production API or PowerSync server.
class StagingEnvironmentBanner extends StatelessWidget {
  final Widget child;
  final AppEnvironmentStatus? statusOverride;

  const StagingEnvironmentBanner({
    super.key,
    required this.child,
    this.statusOverride,
  });

  @override
  Widget build(BuildContext context) {
    return SignalBuilder(
      builder: (context) {
        final env = statusOverride ?? AppEnvironment.instance.status.value;
        if (!env.isNonProduction) {
          return child;
        }
        return Column(
          children: [
            _StagingTopStrip(status: env),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: child,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StagingTopStrip extends StatelessWidget {
  final AppEnvironmentStatus status;

  const _StagingTopStrip({required this.status});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topPad = MediaQuery.paddingOf(context).top;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Material(
        color: AppTheme.warningSubtleBgOf(context),
        child: Semantics(
          container: true,
          label: status.semanticsLabel,
          child: Container(
            key: const ValueKey('staging_environment_banner'),
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(12, topPad + 4, 12, 5),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: AppTheme.warningSubtleBorderOf(context),
                  width: 1,
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  CupertinoIcons.exclamationmark_triangle_fill,
                  size: 20,
                  color: AppTheme.warningInkOf(context),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    status.bannerTitle,
                    textAlign: TextAlign.center,
                    style: context.text.labelMedium!.copyWith(
                      color: AppTheme.warningInkOf(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
