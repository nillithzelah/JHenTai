import 'package:flutter/material.dart';
import 'package:get/get.dart';

class ForkUpdateProgress {
  const ForkUpdateProgress({
    required this.message,
    this.value,
  });

  final String message;
  /// 0.0–1.0 when known; null means indeterminate.
  final double? value;
}

class ForkUpdateProgressDialog extends StatelessWidget {
  const ForkUpdateProgressDialog({
    Key? key,
    required this.progress,
    this.onCancel,
  }) : super(key: key);

  final ValueNotifier<ForkUpdateProgress> progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('versionUpdate'.tr),
      content: ValueListenableBuilder<ForkUpdateProgress>(
        valueListenable: progress,
        builder: (BuildContext context, ForkUpdateProgress current, _) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: current.value),
              const SizedBox(height: 12),
              Text(current.message),
            ],
          );
        },
      ),
      actions: [
        if (onCancel != null)
          TextButton(
            onPressed: onCancel,
            child: Text('cancel'.tr),
          ),
      ],
      actionsPadding: const EdgeInsets.only(left: 16, right: 16, top: 8, bottom: 12),
    );
  }
}
