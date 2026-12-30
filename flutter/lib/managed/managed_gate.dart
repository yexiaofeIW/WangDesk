import 'package:flutter/material.dart';
import 'package:flutter/material.dart' as material;

import '../common.dart';
import 'managed_api.dart';
import 'managed_dingtalk.dart';
import 'managed_session.dart';

class ManagedGatePage extends StatelessWidget {
  const ManagedGatePage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return const _FirstRunWelcome();
  }
}

const _kDefaultManagedServer = 'http://oodbqpoo.qicp.io:21114';

class _FirstRunWelcome extends StatefulWidget {
  const _FirstRunWelcome();

  @override
  State<_FirstRunWelcome> createState() => _FirstRunWelcomeState();
}

class _FirstRunWelcomeState extends State<_FirstRunWelcome> {
  bool _busy = false;
  bool _manual = false;
  String? _error;

  Future<void> _dingTalkLogin() async {
    if (_busy) return;
    final navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ManagedSession.instance.configureServer(_kDefaultManagedServer);
      await showDingTalkQrDialog(navigator.context);
    } catch (error) {
      if (mounted) {
        setState(() => _error = _errorText(error));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_manual) {
      return _ServerSetupForm(
        compact: true,
        onCancel: () => setState(() {
          _manual = false;
          _error = null;
        }),
      );
    }
    final theme = Theme.of(context);
    return _ManagedFormScaffold(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: loadIcon(56),
        ),
        const SizedBox(height: 14),
        Text(
          '欢迎使用 WangDesk',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: theme.textTheme.titleLarge?.color,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '使用企业钉钉扫码，自动配置服务器并登录。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(fontSize: 12),
        ),
        const SizedBox(height: 22),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          onPressed: _busy ? null : _dingTalkLogin,
          child: Text(_busy ? '正在配置服务器…' : '钉钉扫码登录'),
        ),
        const SizedBox(height: 6),
        Text(
          '仅限本企业成员 · 首次扫码自动创建 WangDesk 账号',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _ManagedErrorMessage(message: _error!),
        ],
        const SizedBox(height: 8),
        TextButton(
          style: TextButton.styleFrom(
            textStyle: const TextStyle(fontSize: 13),
          ),
          onPressed: _busy
              ? null
              : () => setState(() {
                    _manual = true;
                    _error = null;
                  }),
          child: const Text('手动输入服务器地址'),
        ),
      ],
    );
  }
}

Future<void> showManagedAuthDialog(
  BuildContext context, {
  bool startRegister = false,
}) async {
  if (!ManagedSession.instance.configured) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _ManagedAuthDialog(startRegister: startRegister),
  );
}

class _ManagedAuthDialog extends StatefulWidget {
  const _ManagedAuthDialog({this.startRegister = false});

  final bool startRegister;

  @override
  State<_ManagedAuthDialog> createState() => _ManagedAuthDialogState();
}

class _ManagedAuthDialogState extends State<_ManagedAuthDialog> {
  @override
  void initState() {
    super.initState();
    ManagedSession.instance.addListener(_onSessionChanged);
  }

  @override
  void dispose() {
    ManagedSession.instance.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    final session = ManagedSession.instance;
    if (session.loggedIn || !session.configured) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(
          headlineSmall: theme.textTheme.headlineSmall?.copyWith(fontSize: 18),
          bodyLarge: theme.textTheme.bodyLarge?.copyWith(fontSize: 13),
          bodyMedium: theme.textTheme.bodyMedium?.copyWith(fontSize: 12),
          bodySmall: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
          labelLarge: theme.textTheme.labelLarge?.copyWith(fontSize: 13),
        ),
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: material.Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SizedBox(
          width: 330,
          child: Stack(
            children: [
              _LoginForm(
                startRegister: widget.startRegister,
                shrinkWrap: true,
              ),
              Positioned(
                top: 6,
                right: 6,
                child: IconButton(
                  tooltip: translate('Close'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, size: 20),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints.tightFor(width: 36, height: 36),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerSetupForm extends StatefulWidget {
  const _ServerSetupForm({
    Key? key,
    this.initialAddress,
    this.title,
    this.onCancel,
    this.onConnected,
    this.compact = false,
    this.shrinkWrap = false,
  }) : super(key: key);

  final String? initialAddress;
  final String? title;
  final VoidCallback? onCancel;
  final VoidCallback? onConnected;
  final bool compact;
  final bool shrinkWrap;

  @override
  State<_ServerSetupForm> createState() => _ServerSetupFormState();
}

class _ServerSetupFormState extends State<_ServerSetupForm> {
  final _addressController = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _addressController.text = widget.initialAddress ?? '';
  }

  @override
  void dispose() {
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final address = _addressController.text.trim();
    if (address.isEmpty) {
      setState(() => _error = translate('Server address is required'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ManagedSession.instance.configureServer(address);
      if (mounted && widget.onConnected != null) {
        widget.onConnected!();
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = _errorText(error));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _ManagedFormScaffold(
      shrinkWrap: widget.shrinkWrap,
      children: [
        Text(
          widget.title ?? translate('Connect to server'),
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontSize: widget.compact ? 18 : null,
            fontWeight: widget.compact ? FontWeight.w600 : null,
          ),
        ),
        SizedBox(height: widget.compact ? 6 : 10),
        Text(
          translate(
              'Enter your RustDesk server address to configure this client.'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: widget.compact ? 12 : null,
          ),
        ),
        SizedBox(height: widget.compact ? 16 : 26),
        TextField(
          controller: _addressController,
          autofocus: true,
          enabled: !_busy,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            if (_error != null) {
              setState(() => _error = null);
            }
          },
          style: widget.compact ? const TextStyle(fontSize: 11) : null,
          decoration: InputDecoration(
            labelText: translate('Server address'),
            hintText: 'rd.example.com',
            prefixIcon: const Icon(Icons.link),
            border: const OutlineInputBorder(),
            labelStyle: widget.compact ? const TextStyle(fontSize: 12) : null,
            floatingLabelStyle:
                widget.compact ? const TextStyle(fontSize: 12) : null,
            hintStyle: widget.compact ? const TextStyle(fontSize: 12) : null,
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _ManagedErrorMessage(message: _error!),
        ],
        const SizedBox(height: 20),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          onPressed: _busy ? null : _submit,
          child: Text(
            _busy ? translate('Connecting...') : translate('Connect to server'),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          translate(
              'Use an HTTP or HTTPS address. Other settings are loaded automatically.'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: widget.compact ? 11 : null,
          ),
        ),
        if (widget.onCancel != null) ...[
          const SizedBox(height: 4),
          TextButton(
            style: TextButton.styleFrom(
              textStyle: const TextStyle(fontSize: 13),
            ),
            onPressed: _busy ? null : widget.onCancel,
            child: Text(translate('Back')),
          ),
        ],
      ],
    );
  }
}

Future<void> showManagedChangeServerDialog(BuildContext context) async {
  if (!ManagedSession.instance.configured) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => material.Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: 330,
        child: Stack(
          children: [
            _ServerSetupForm(
              initialAddress: ManagedSession.instance.serverUrl,
              title: translate('Change server'),
              compact: true,
              shrinkWrap: true,
              onCancel: () => Navigator.of(dialogContext).pop(),
              onConnected: () => Navigator.of(dialogContext).pop(),
            ),
            Positioned(
              top: 6,
              right: 6,
              child: IconButton(
                tooltip: translate('Close'),
                onPressed: () => Navigator.of(dialogContext).pop(),
                icon: const Icon(Icons.close, size: 20),
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints.tightFor(width: 36, height: 36),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _LoginForm extends StatefulWidget {
  const _LoginForm({
    Key? key,
    this.startRegister = false,
    this.shrinkWrap = false,
  }) : super(key: key);

  final bool startRegister;
  final bool shrinkWrap;

  @override
  State<_LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<_LoginForm> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _busy = false;
  bool _registerMode = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _registerMode = widget.startRegister;
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_usernameController.text.trim().isEmpty) {
      setState(() => _error = translate('Username missed'));
      return;
    }
    if (_passwordController.text.isEmpty) {
      setState(() => _error = translate('Password missed'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ManagedSession.instance.login(
        _usernameController.text,
        _passwordController.text,
      );
    } catch (error) {
      if (mounted) {
        setState(() => _error = _errorText(error));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _dingTalkLogin() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await showDingTalkQrDialog(context);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_registerMode) {
      return _InvitationRegisterForm(
        onBack: () => setState(() => _registerMode = false),
        shrinkWrap: widget.shrinkWrap,
      );
    }
    return _ManagedFormScaffold(
      shrinkWrap: widget.shrinkWrap,
      children: [
        Text(
          translate('Login'),
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _usernameController,
          autofocus: true,
          enabled: !_busy,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.username],
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: translate('Username'),
            prefixIcon: const Icon(Icons.person_outline),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _passwordController,
          enabled: !_busy,
          obscureText: true,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.password],
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: translate('Password'),
            prefixIcon: const Icon(Icons.password),
            border: const OutlineInputBorder(),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _ManagedErrorMessage(message: _error!),
        ],
        const SizedBox(height: 20),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          onPressed: _busy ? null : _submit,
          child: Text(
            _busy ? translate('Logging in...') : translate('Login'),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          onPressed: _busy ? null : _dingTalkLogin,
          child: const Text('钉钉扫码登录'),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('还没有账号？', style: theme.textTheme.bodySmall),
            TextButton(
              style: TextButton.styleFrom(
                textStyle: const TextStyle(fontSize: 13),
              ),
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _registerMode = true;
                        _error = null;
                      }),
              child: Text(translate('Register account')),
            ),
          ],
        ),
      ],
    );
  }
}

class _InvitationRegisterForm extends StatefulWidget {
  const _InvitationRegisterForm({
    required this.onBack,
    Key? key,
    this.shrinkWrap = false,
  }) : super(key: key);

  final VoidCallback onBack;
  final bool shrinkWrap;

  @override
  State<_InvitationRegisterForm> createState() =>
      _InvitationRegisterFormState();
}

class _InvitationRegisterFormState extends State<_InvitationRegisterForm> {
  final _inviteController = TextEditingController();
  final _usernameController = TextEditingController();
  final _displayNameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _busy = false;
  bool _inviteVerified = false;
  String? _error;

  @override
  void dispose() {
    _inviteController.dispose();
    _usernameController.dispose();
    _displayNameController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_inviteController.text.trim().isEmpty) {
      setState(() => _error = translate('Invite code is required'));
      return;
    }
    if (!_inviteVerified) {
      await _verifyInvite();
      return;
    }
    if (_usernameController.text.trim().isEmpty) {
      setState(() => _error = translate('Username missed'));
      return;
    }
    if (_passwordController.text.isEmpty) {
      setState(() => _error = translate('Password missed'));
      return;
    }
    if (_passwordController.text != _confirmPasswordController.text) {
      setState(() => _error = translate('Passwords do not match'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ManagedSession.instance.register(
        _inviteController.text,
        _usernameController.text,
        _passwordController.text,
        _displayNameController.text,
      );
    } catch (error) {
      if (mounted) {
        setState(() => _error = _errorText(error));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _verifyInvite() async {
    if (_busy) return;
    if (_inviteController.text.trim().isEmpty) {
      setState(() => _error = translate('Invite code is required'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _inviteVerified = false;
    });
    try {
      await ManagedSession.instance.verifyInvite(_inviteController.text);
      if (mounted) {
        setState(() => _inviteVerified = true);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = _errorText(error));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Widget _buildAccountForm(BuildContext context) {
    final theme = Theme.of(context);
    return _ManagedFormScaffold(
      compact: true,
      shrinkWrap: widget.shrinkWrap,
      children: [
        Text(
          translate('Register account'),
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _usernameController,
          autofocus: true,
          enabled: !_busy,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.username],
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: translate('Username'),
            prefixIcon: const Icon(Icons.person_outline),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _displayNameController,
          enabled: !_busy,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: translate('Display name (optional)'),
            prefixIcon: const Icon(Icons.badge_outlined),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _passwordController,
          enabled: !_busy,
          obscureText: true,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.newPassword],
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: translate('Password'),
            prefixIcon: const Icon(Icons.password),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _confirmPasswordController,
          enabled: !_busy,
          obscureText: true,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.newPassword],
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: translate('Confirm password'),
            prefixIcon: const Icon(Icons.password),
            border: const OutlineInputBorder(),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          _ManagedErrorMessage(message: _error!),
        ],
        const SizedBox(height: 16),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          onPressed: _busy ? null : _submit,
          child: Text(
            _busy ? translate('Registering...') : translate('Register'),
          ),
        ),
        const SizedBox(height: 4),
        TextButton(
          style: TextButton.styleFrom(
            textStyle: const TextStyle(fontSize: 13),
          ),
          onPressed: _busy ? null : widget.onBack,
          child: Text(translate('Back to login')),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_inviteVerified) {
      return _buildAccountForm(context);
    }
    return _ManagedFormScaffold(
      shrinkWrap: widget.shrinkWrap,
      children: [
        Text(
          translate('Register account'),
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _inviteController,
          autofocus: true,
          enabled: !_busy,
          textInputAction: TextInputAction.next,
          onChanged: (_) {
            if (_error != null || _inviteVerified) {
              setState(() {
                _error = null;
                _inviteVerified = false;
              });
            }
          },
          decoration: InputDecoration(
            labelText: translate('Invite code'),
            prefixIcon: const Icon(Icons.confirmation_number_outlined),
            border: const OutlineInputBorder(),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _ManagedErrorMessage(message: _error!),
        ],
        const SizedBox(height: 20),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          onPressed: _busy ? null : _verifyInvite,
          child: Text(
            _busy ? translate('Verifying...') : translate('Verify invite code'),
          ),
        ),
        const SizedBox(height: 8),
        TextButton(
          style: TextButton.styleFrom(
            textStyle: const TextStyle(fontSize: 13),
          ),
          onPressed: _busy ? null : widget.onBack,
          child: Text(translate('Back to login')),
        ),
      ],
    );
  }
}

class _ManagedFormScaffold extends StatelessWidget {
  const _ManagedFormScaffold({
    required this.children,
    this.compact = false,
    this.shrinkWrap = false,
  });

  final List<Widget> children;
  final bool compact;
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    final content = SingleChildScrollView(
      padding: EdgeInsets.all(compact ? 12 : 22),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: Theme.of(context).dividerColor.withOpacity(0.4),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              24,
              compact ? 16 : 24,
              24,
              compact ? 12 : 16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ),
    );
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: shrinkWrap ? content : Center(child: content),
    );
  }
}

class _ManagedErrorMessage extends StatelessWidget {
  const _ManagedErrorMessage({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withOpacity(0.55),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: scheme.error, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              message,
              style: TextStyle(color: scheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

String _errorText(Object error) {
  if (error is ManagedApiException) {
    final message = translate(error.message);
    final detail = error.detail?.trim() ?? '';
    return detail.isEmpty ? message : '$message\n$detail';
  }
  return error.toString();
}
