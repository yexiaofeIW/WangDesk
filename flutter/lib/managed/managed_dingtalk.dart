import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'managed_api.dart';
import 'managed_session.dart';

Future<bool?> showDingTalkQrDialog(
  BuildContext context, {
  bool binding = false,
}) =>
    showDialog<bool>(
      context: context,
      builder: (_) => _DingTalkQrDialog(binding: binding),
    );

class _DingTalkQrDialog extends StatefulWidget {
  const _DingTalkQrDialog({required this.binding});

  final bool binding;

  @override
  State<_DingTalkQrDialog> createState() => _DingTalkQrDialogState();
}

class _DingTalkQrDialogState extends State<_DingTalkQrDialog> {
  ManagedDingTalkStart? _start;
  Timer? _timer;
  String? _error;
  String _hint = '正在生成钉钉登录二维码…';
  bool _done = false;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _begin() async {
    try {
      final start = widget.binding
          ? await ManagedSession.instance.startDingTalkBind()
          : await ManagedSession.instance.startDingTalkLogin();
      if (!mounted) return;
      setState(() {
        _start = start;
        _error = null;
        _hint = '请用钉钉 App 扫码并确认登录';
      });
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
      _poll();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _dingTalkErrorText(error));
    }
  }

  Future<void> _poll() async {
    final start = _start;
    if (start == null || _polling || _done) return;
    _polling = true;
    try {
      final result = await ManagedSession.instance.pollDingTalk(
        start.state,
        start.pollToken,
      );
      if (!mounted) return;
      if (result.status == 'success') {
        _done = true;
        _timer?.cancel();
        if (widget.binding) {
          try {
            await ManagedSession.instance.refreshDingTalkBinding();
          } catch (_) {}
          if (mounted) Navigator.of(context).pop(true);
        } else {
          final login = result.login;
          if (login == null) {
            setState(() {
              _error = '服务器返回的登录结果无效';
              _done = false;
            });
            return;
          }
          setState(() => _hint = '登录成功，正在进入…');
          await ManagedSession.instance.completeDingTalkLogin(login);
          if (mounted) Navigator.of(context).pop(true);
        }
      } else if (result.status == 'error' || result.status == 'expired') {
        _done = true;
        _timer?.cancel();
        setState(() => _error = result.message ?? '钉钉验证失败，请重试');
      }
    } catch (error) {
      if (mounted) setState(() => _hint = '网络暂时不稳定，正在重新查询…');
    } finally {
      _polling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = widget.binding ? '绑定钉钉账号' : '钉钉扫码登录';
    final hint = widget.binding
        ? '扫码后会把当前钉钉账号绑定到你的 WangDesk 账号'
        : '仅限本企业成员 · 首次扫码会自动创建 WangDesk 账号';
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(Icons.qr_code_2, size: 20),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                )
              else if (_start == null)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else ...[
                Container(
                  width: 220,
                  height: 220,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: QrImageView(
                    data: _start!.authorizeUrl,
                    size: 204,
                    version: QrVersions.auto,
                    backgroundColor: Colors.white,
                    gapless: false,
                    semanticsLabel: '钉钉扫码登录二维码',
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  _hint,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  hint,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.hintColor,
                  ),
                ),
                const SizedBox(height: 2),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('取消'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _dingTalkErrorText(Object error) {
  if (error is ManagedApiException) return error.displayText;
  return error.toString();
}
