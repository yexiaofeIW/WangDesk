import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher_string.dart';

import 'managed_session.dart';

Future<void> showManagedUpdateDialog(BuildContext context) async {
  final session = ManagedSession.instance;
  if (!session.updateAvailable) return;
  final shouldDownload = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      title: Text(
        '发现新版本 v${session.latestVersion}',
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 360,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前版本 v${session.currentVersion.isEmpty ? session.latestVersion : session.currentVersion}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                if (session.updateBuildDate.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    '构建日期：${session.updateBuildDate}',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  session.releaseNotes.trim().isEmpty
                      ? '本次更新包含稳定性与体验优化。'
                      : session.releaseNotes.trim(),
                  style: const TextStyle(fontSize: 13, height: 1.5),
                ),
                const SizedBox(height: 12),
                const Text(
                  '下载链接',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  session.updateDownloadUrl,
                  style: const TextStyle(fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          style: TextButton.styleFrom(
            textStyle: const TextStyle(fontSize: 13),
          ),
          child: const Text('稍后'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          child: const Text('立即下载'),
        ),
      ],
    ),
  );
  if (shouldDownload == true && session.updateDownloadUrl.isNotEmpty) {
    await launchUrlString(session.updateDownloadUrl);
  }
}
