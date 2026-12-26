import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common.dart';
import '../desktop/pages/desktop_home_page.dart' show setPasswordDialog;
import '../models/platform_model.dart';

Future<void> showManagedLocalDeviceInfo(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _ManagedLocalDeviceDialog(),
  );
}

class _ManagedLocalDeviceDialog extends StatefulWidget {
  const _ManagedLocalDeviceDialog({Key? key}) : super(key: key);

  @override
  State<_ManagedLocalDeviceDialog> createState() =>
      _ManagedLocalDeviceDialogState();
}

class _ManagedLocalDeviceDialogState extends State<_ManagedLocalDeviceDialog> {
  Timer? _timer;
  bool _reading = false;
  bool _showPassword = true;
  bool _showOneTimePassword = true;
  String _id = '';
  String _password = '';
  int _statusNum = -1;

  @override
  void initState() {
    super.initState();
    _read();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _read());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    try {
      final id = (await bind.mainGetMyId()).trim();
      final temporaryPassword = (await bind.mainGetTemporaryPassword()).trim();
      final method =
          (await bind.mainGetOption(key: 'verification-method')).trim();
      final approveMode =
          (await bind.mainGetOption(key: 'approve-mode')).trim();
      final showOneTime =
          approveMode != 'click' && method != 'use-permanent-password';
      var statusNum = -1;
      try {
        final status = jsonDecode(await bind.mainGetConnectStatus());
        if (status is Map) {
          statusNum = (status['status_num'] as num?)?.toInt() ?? -1;
        }
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _id = id;
        _showOneTimePassword = showOneTime;
        _password = showOneTime && temporaryPassword.isNotEmpty
            ? temporaryPassword
            : '-';
        _statusNum = statusNum;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _id = '';
          _password = '-';
          _statusNum = -1;
        });
      }
    } finally {
      _reading = false;
    }
  }

  String get _statusText {
    if (_statusNum == 1) return translate('Ready');
    if (_statusNum == 0) return translate('connecting_status');
    return translate('not_ready_status');
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showToast(translate('Copied'));
  }

  Future<void> _refreshTemporaryPassword() async {
    bind.mainUpdateTemporaryPassword();
    await Future.delayed(const Duration(milliseconds: 500));
    await _read();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final passwordText =
        _showPassword ? _password : List.filled(_password.length, '•').join();
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.computer, color: MyTheme.accent),
          const SizedBox(width: 10),
          Expanded(child: Text(translate('Local device info'))),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('ID', style: theme.textTheme.labelLarge),
              const SizedBox(height: 3),
              Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      _id.isEmpty ? translate('Generating ...') : _id,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: translate('Copy'),
                    onPressed: _id.isEmpty ? null : () => _copy(_id),
                    icon: const Icon(Icons.copy),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                translate('One-time Password'),
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      passwordText.isEmpty ? '-' : passwordText,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (_showOneTimePassword)
                    IconButton(
                      tooltip: translate(
                        _showPassword ? 'Hide password' : 'Show password',
                      ),
                      onPressed: () =>
                          setState(() => _showPassword = !_showPassword),
                      icon: Icon(
                        _showPassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  IconButton(
                    tooltip: translate('Copy'),
                    onPressed: _password == '-' ? null : () => _copy(_password),
                    icon: const Icon(Icons.copy),
                  ),
                ],
              ),
              if (!_showOneTimePassword)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    translate('Temporary password is disabled'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 10),
              Text(
                '${translate('Status')}: $_statusText',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed:
                        _showOneTimePassword ? _refreshTemporaryPassword : null,
                    icon: const Icon(Icons.refresh),
                    label: Text(translate('Refresh Password')),
                  ),
                  FilledButton.icon(
                    onPressed: setPasswordDialog,
                    icon: const Icon(Icons.key),
                    label: Text(translate('Change Password')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(translate('Close')),
        ),
      ],
    );
  }
}
