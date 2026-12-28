import 'app_failure.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'cloud_backup.dart';
import 'miau_oauth_browser.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'miau_spacing.dart';

enum MiauAuthMode { signIn, signUp, recovery }

/// A single themed, responsive form, shared by welcome and settings.
class MiauAuthDialog extends StatefulWidget {
  const MiauAuthDialog({
    super.key,
    required this.cloud,
    required this.mode,
    this.centralOnly = false,
    this.reconnectUser,
  }) : assert(reconnectUser == null || centralOnly);
  final MiauCloud cloud;
  final MiauAuthMode mode;
  final bool centralOnly;
  final String? reconnectUser;

  static bool centralAvailable(MiauCloud cloud) =>
      cloud.oauth != null &&
      (kIsWeb
          ? const bool.fromEnvironment('MIAU_OAUTH_WEB_ENABLED') &&
                MiauOAuthBrowser.available
          : defaultTargetPlatform == TargetPlatform.android);
  @override
  State<MiauAuthDialog> createState() => _MiauAuthDialogState();
}

/// Opens the approved same-account flow without first-login or backup actions.
/// Callers guard concurrent sync and report the result in their own UI.
Future<bool> showMiauReconnectDialog(
  BuildContext context,
  MiauCloud cloud,
) async {
  final user = await cloud.requireAccount();
  if (!context.mounted ||
      !cloud.canReconnectOAuth ||
      !MiauAuthDialog.centralAvailable(cloud)) {
    return false;
  }
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => MiauAuthDialog(
      cloud: cloud,
      mode: MiauAuthMode.signIn,
      centralOnly: true,
      reconnectUser: user,
    ),
  );
  if (ok != true) return false;
  final verifiedRevision = MiauCloud.localAccountRevision.value;
  await cloud.requireAccount(expectedUser: user);
  if (verifiedRevision != MiauCloud.localAccountRevision.value ||
      cloud.oauth == null ||
      cloud.session?['oauth_client_id'] != cloud.oauth!.clientId) {
    throw const CloudFailure('Não foi possível confirmar a reconexão.');
  }
  return context.mounted;
}

class _MiauAuthDialogState extends State<MiauAuthDialog>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('com.clara.miauboxd/app');
  bool _waitingOAuth = false;
  bool get _centralAvailable => MiauAuthDialog.centralAvailable(widget.cloud);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.centralOnly && _centralAvailable) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startOAuth();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _waitingOAuth) {
      _checkOAuthCallback();
    }
  }

  Future<void> _startOAuth() async {
    if (_busy || _waitingOAuth) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Discard callbacks from older attempts before launching.
      if (!kIsWeb) {
        await _channel.invokeMethod<String>('consumeOAuthCallback');
      }
      final uri = await widget.cloud.beginOAuth(
        reconnectUser: widget.reconnectUser,
      );
      if (!mounted) {
        await widget.cloud.cancelOAuth();
        return;
      }
      setState(() {
        _waitingOAuth = true;
        _message = 'Conclua o acesso no navegador e volte ao aplicativo.';
      });
      if (kIsWeb) {
        MiauOAuthBrowser.open(uri);
        return;
      }
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw const CloudFailure('Não foi possível abrir a Conta Miau.');
      }
    } catch (error) {
      await widget.cloud.cancelOAuth();
      if (mounted) {
        setState(() {
          _waitingOAuth = false;
          _error = error is CloudFailure
              ? error.message
              : 'Não foi possível abrir a Conta Miau. Tente novamente.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_waitingOAuth && !kIsWeb) await _checkOAuthCallback();
      }
    }
  }

  Future<void> _checkOAuthCallback() async {
    if (_busy || !_waitingOAuth || !mounted || kIsWeb) return;
    setState(() => _busy = true);
    try {
      final raw = await _channel.invokeMethod<String>('consumeOAuthCallback');
      if (raw == null) return;
      await widget.cloud.completeOAuth(Uri.parse(raw));
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      await widget.cloud.cancelOAuth();
      if (mounted) {
        setState(() {
          _waitingOAuth = false;
          _error = error is CloudFailure
              ? error.message
              : 'Não foi possível concluir o acesso.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelCentral() async {
    if (_busy) return;
    await widget.cloud.cancelOAuth();
    if (mounted) {
      setState(() {
        _waitingOAuth = false;
        _message = null;
      });
    }
  }

  final _form = GlobalKey<FormState>();
  final _email = TextEditingController(),
      _password = TextEditingController(),
      _confirm = TextEditingController(),
      _code = TextEditingController();
  late MiauAuthMode _mode = widget.mode;
  bool _busy = false,
      _obscure = true,
      _codeSent = false,
      _confirmationSent = false;
  String? _error, _message;
  DateTime? _lastConfirmationSent;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    _code.dispose();
    super.dispose();
  }

  void _switch(MiauAuthMode mode) {
    if (_waitingOAuth) return;
    setState(() {
      _mode = mode;
      _codeSent = false;
      _confirmationSent = false;
      _lastConfirmationSent = null;
      _error = null;
      _message = null;
      _password.clear();
      _confirm.clear();
      _code.clear();
      _obscure = true;
    });
  }

  void _showConfirmation({required bool sent}) {
    setState(() {
      _mode = MiauAuthMode.signUp;
      _confirmationSent = true;
      _lastConfirmationSent = sent ? DateTime.now() : null;
      _password.clear();
      _confirm.clear();
      _code.clear();
      _error = null;
      _message = sent
          ? 'Digite o código enviado ao seu e-mail para confirmar a conta.'
          : 'Sua conta ainda não foi confirmada. Digite o código recebido ou solicite outro.';
    });
  }

  Future<void> _resendConfirmation() async {
    if (_busy) return;
    final last = _lastConfirmationSent;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 60)) {
      setState(() => _error = 'Aguarde um minuto antes de reenviar.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.cloud.resendSignup(_email.text.trim());
      if (!mounted) return;
      setState(() {
        _lastConfirmationSent = DateTime.now();
        _code.clear();
        _message = 'Novo código solicitado. Confira seu e-mail e o spam.';
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is CloudFailure
              ? error.message
              : AppFailure.describe(error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_busy || _waitingOAuth || !(_form.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final email = _email.text.trim();
    try {
      if (_confirmationSent) {
        await widget.cloud.confirmSignup(email, _code.text.trim());
        if (mounted) Navigator.pop(context, true);
      } else if (_mode == MiauAuthMode.recovery) {
        if (!_codeSent) {
          await widget.cloud.requestRecovery(email);
          if (mounted) {
            setState(() {
              _codeSent = true;
              _message = 'Se houver uma conta com esse e-mail, você receberá um código de recuperação.';
            });
          }
        } else {
          await widget.cloud.resetPassword(
            email,
            _code.text.trim(),
            _password.text,
          );
          if (mounted) {
            _switch(MiauAuthMode.signIn);
            setState(
              () => _message = 'Senha redefinida. Entre com a nova senha.',
            );
          }
        }
      } else if (_mode == MiauAuthMode.signUp) {
        final signed = await widget.cloud.signUp(email, _password.text);
        if (!mounted) return;
        if (signed) {
          Navigator.pop(context, true);
          return;
        }
        _showConfirmation(sent: true);
      } else {
        await widget.cloud.signIn(email, _password.text);
        if (mounted) Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) {
        if (_mode == MiauAuthMode.signIn &&
            error is CloudFailure &&
            error.code == 'email_not_confirmed') {
          _showConfirmation(sent: false);
        } else {
          setState(
            () => _error =
                _confirmationSent &&
                    error is CloudFailure &&
                    error.code == 'otp_expired'
                ? 'Código inválido ou expirado. Solicite outro código.'
                : error is CloudFailure
                ? error.message
                : AppFailure.describe(error),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _centralDialog(BuildContext context) {
    return PopScope(
      canPop: !_busy && !_waitingOAuth,
      child: AlertDialog(
        title: Text(
          widget.reconnectUser == null ? 'Conta Miau' : 'Reconectar Conta Miau',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.reconnectUser == null
                  ? 'Entre ou crie sua conta com Google ou e-mail no navegador.'
                  : 'Entre com a mesma Conta Miau. Sua biblioteca e seu acesso anterior permanecem até confirmar a reconexão.',
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (_message != null) ...[
              const SizedBox(height: 12),
              Text(_message!),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (_waitingOAuth && !kIsWeb)
              OutlinedButton(
                onPressed: _busy ? null : _checkOAuthCallback,
                child: const Text('Concluir acesso'),
              ),
            if (!_waitingOAuth && _centralAvailable)
              FilledButton(
                onPressed: _busy ? null : _startOAuth,
                child: const Text('Abrir Conta Miau'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy
                ? null
                : () async {
                    await _cancelCentral();
                    if (context.mounted) Navigator.pop(context, false);
                  },
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.centralOnly) return _centralDialog(context);
    final theme = Theme.of(context);
    final recovery = _mode == MiauAuthMode.recovery,
        create = _mode == MiauAuthMode.signUp;
    final title = _confirmationSent
        ? 'Confirme seu e-mail'
        : recovery
        ? 'Recuperar acesso'
        : create
        ? 'Crie sua Conta Miau'
        : 'Entre na Conta Miau';
    return PopScope(
      canPop: !_busy && !_waitingOAuth,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: AutofillGroup(
              child: Form(
                key: _form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 68,
                        height: 68,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Image.asset(
                          'assets/icon.png',
                          cacheWidth: 320,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      recovery
                          ? 'Crie ou redefina sua senha por código, inclusive se entrou antes com Google.'
                          : 'Uma conta para seus aplicativos Miau.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_centralAvailable &&
                        !recovery &&
                        !_confirmationSent) ...[
                      FilledButton.icon(
                        onPressed: _busy || _waitingOAuth ? null : _startOAuth,
                        icon: const Icon(Icons.pets_rounded),
                        label: const Text('Entrar com a Conta Miau'),
                      ),
                      if (_waitingOAuth) ...[
                        const SizedBox(height: MiauSpacing.buttonGap),
                        OutlinedButton(
                          onPressed: _busy ? null : _checkOAuthCallback,
                          child: const Text('Concluir acesso'),
                        ),
                        const SizedBox(height: MiauSpacing.buttonGap),
                        TextButton(
                          onPressed: _busy ? null : _cancelCentral,
                          child: const Text('Cancelar acesso pelo navegador'),
                        ),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                        'ou use e-mail e senha',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (!recovery && !_confirmationSent)
                      SegmentedButton<MiauAuthMode>(
                        segments: const [
                          ButtonSegment(
                            value: MiauAuthMode.signIn,
                            label: Text('Entrar'),
                          ),
                          ButtonSegment(
                            value: MiauAuthMode.signUp,
                            label: Text('Criar conta'),
                          ),
                        ],
                        selected: {_mode},
                        onSelectionChanged: _busy
                            ? null
                            : (value) => _switch(value.first),
                      ),
                    if (!recovery && !_confirmationSent)
                      const SizedBox(height: 16),
                    if (_message != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          _message!,
                          style: TextStyle(color: theme.colorScheme.primary),
                        ),
                      ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          _error!,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    if (!_confirmationSent) ...[
                      if (create && !_confirmationSent) ...[
                        Text(
                          'Já tem Conta Miau? Entre com o e-mail cadastrado ou use o Google com esse mesmo e-mail confirmado. Se ainda não tem senha, use a recuperação por código.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                      ],
                      TextFormField(
                        controller: _email,
                        enabled: !_busy && !_codeSent,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'E-mail',
                          prefixIcon: Icon(Icons.mail_outline_rounded),
                        ),
                        validator: (value) =>
                            RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                                .hasMatch((value ?? '').trim())
                            ? null
                            : 'Informe um e-mail válido.',
                      ),
                      if (recovery && _codeSent) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _code,
                          enabled: !_busy,
                          keyboardType: TextInputType.number,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          decoration: const InputDecoration(
                            labelText: 'Código recebido',
                            prefixIcon: Icon(Icons.pin_outlined),
                          ),
                          validator: (value) =>
                              RegExp(r'^\d{6,10}$')
                                  .hasMatch((value ?? '').trim())
                              ? null
                              : 'Confira o código.',
                        ),
                      ],
                      if (!recovery || _codeSent) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _password,
                          enabled: !_busy,
                          obscureText: _obscure,
                          autofillHints: [
                            create || recovery
                                ? AutofillHints.newPassword
                                : AutofillHints.password,
                          ],
                          decoration: InputDecoration(
                            labelText: recovery ? 'Nova senha' : 'Senha',
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              tooltip: _obscure
                                  ? 'Mostrar senha'
                                  : 'Ocultar senha',
                              onPressed: () =>
                                  setState(() => _obscure = !_obscure),
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                          validator: (value) =>
                              (value ?? '').length <
                                  (create || recovery ? 8 : 1)
                              ? (create || recovery
                                    ? 'Use pelo menos 8 caracteres.'
                                    : 'Informe sua senha.')
                              : null,
                        ),
                        if (create || recovery) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Crie uma senha exclusiva para a Conta Miau. Não reutilize senhas de outros aplicativos ou sites. Se possível, use um gerenciador de senhas.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _confirm,
                            enabled: !_busy,
                            obscureText: _obscure,
                            decoration: const InputDecoration(
                              labelText: 'Confirme a senha',
                              prefixIcon: Icon(Icons.lock_outline_rounded),
                            ),
                            validator: (value) => value != _password.text
                                ? 'As senhas não coincidem.'
                                : null,
                          ),
                        ],
                      ],
                      if (!recovery && !create)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _busy
                                ? null
                                : () => _switch(MiauAuthMode.recovery),
                            child: const Text('Esqueci minha senha'),
                          ),
                        ),
                      if (!recovery)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'No primeiro acesso, salvamos sua biblioteca local na conta se ainda não houver backup. Dados existentes não serão sobrescritos.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: _busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(
                                recovery
                                    ? (_codeSent
                                          ? 'Redefinir senha'
                                          : 'Enviar código')
                                    : create
                                    ? 'Criar minha conta'
                                    : 'Entrar',
                              ),
                      ),
                      if (recovery && _codeSent)
                        const SizedBox(height: MiauSpacing.buttonGap),
                      if (recovery && _codeSent)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _codeSent = false;
                                  _code.clear();
                                  _password.clear();
                                  _confirm.clear();
                                  _message = null;
                                }),
                          child: const Text('Solicitar novo código'),
                        ),
                    ] else ...[
                      Text(
                        _email.text.trim(),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _code,
                        enabled: !_busy,
                        keyboardType: TextInputType.number,
                        autofillHints: const [AutofillHints.oneTimeCode],
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => _submit(),
                        decoration: const InputDecoration(
                          labelText: 'Código de confirmação',
                          prefixIcon: Icon(Icons.pin_outlined),
                        ),
                        validator: (value) =>
                            RegExp(r'^\d{6,10}$').hasMatch((value ?? '').trim())
                            ? null
                            : 'Informe o código recebido.',
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: _busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Confirmar e entrar'),
                      ),
                      const SizedBox(height: MiauSpacing.buttonGap),
                      TextButton(
                        onPressed: _busy ? null : _resendConfirmation,
                        child: const Text('Reenviar código'),
                      ),
                      const SizedBox(height: MiauSpacing.buttonGap),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _switch(MiauAuthMode.signIn),
                        child: const Text('Já confirmei pelo link / entrar'),
                      ),
                    ],
                    if (recovery) ...[
                      const SizedBox(height: MiauSpacing.buttonGap),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _switch(MiauAuthMode.signIn),
                        child: const Text('Voltar para entrar'),
                      ),
                    ],
                    const SizedBox(height: MiauSpacing.buttonGap),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : _waitingOAuth
                          ? null
                          : () => Navigator.pop(context, false),
                      child: const Text('Continuar sem conta'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
