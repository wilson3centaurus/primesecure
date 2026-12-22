import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';

import '../store.dart';

/// Connects the phone with the one-time invite from the school (WhatsApp) and the last
/// 4 characters of the guardian's national ID. Also used for "Add another child".
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.store, this.addingChild = false});
  final ParentStore store;
  final bool addingChild;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _code = TextEditingController();
  final _id = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fill();
    widget.store.incomingCode.addListener(_fill);
  }

  void _fill() {
    final c = widget.store.incomingCode.value;
    if (c != null && c.isNotEmpty) setState(() => _code.text = c);
  }

  @override
  void dispose() {
    widget.store.incomingCode.removeListener(_fill);
    _code.dispose();
    _id.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final code = _code.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final id = _id.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (code.length != 12) return setState(() => _error = 'The invite code has 12 letters and numbers, like ABCD-EFGH-JKLM.');
    if (id.length != 4) return setState(() => _error = 'Enter the last 4 characters of your national ID.');
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.store.redeem(code, id, label: 'PrimeParent');
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
    if (error == null && widget.addingChild) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final body = ListView(padding: const EdgeInsets.all(24), children: [
      if (!widget.addingChild) ...[
        const SizedBox(height: 24),
        const Icon(Icons.favorite_rounded, size: 56, color: PrimeTheme.brand),
        const SizedBox(height: 16),
        Text('Welcome to PrimeParent', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700), textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(
          "See that your child's PrimeBook is safe, where it last was, and how it is used for learning. We REALLY care, and we know you do too.",
          style: t.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 28),
      ],
      TextField(
        controller: _code,
        textCapitalization: TextCapitalization.characters,
        autocorrect: false,
        decoration: const InputDecoration(labelText: 'Invite code', hintText: 'ABCD-EFGH-JKLM', helperText: 'From the school\'s WhatsApp message'),
      ),
      const SizedBox(height: 16),
      TextField(
        controller: _id,
        textCapitalization: TextCapitalization.characters,
        autocorrect: false,
        maxLength: 6,
        decoration: const InputDecoration(
          labelText: 'Last 4 characters of your national ID',
          helperText: 'The ID you gave when the PrimeBook was registered',
          counterText: '',
        ),
        onSubmitted: (_) => _connect(),
      ),
      if (_error != null) ...[
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFFFF4E0), borderRadius: BorderRadius.circular(12)),
          child: Text(_error!, style: const TextStyle(color: Color(0xFF8A5300))),
        ),
      ],
      const SizedBox(height: 24),
      FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        onPressed: _busy ? null : _connect,
        child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Text('Connect'),
      ),
      const SizedBox(height: 20),
      Text(
        "No invite yet? Ask your child's school. They send it on WhatsApp once the PrimeBook is registered to you.",
        style: t.bodySmall,
        textAlign: TextAlign.center,
      ),
    ]);
    return Scaffold(
      appBar: widget.addingChild ? AppBar(title: const Text('Add another child')) : null,
      body: SafeArea(child: body),
    );
  }
}
