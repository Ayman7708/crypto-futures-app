import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';

void main() => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: const Color(0xFF0B0E11)),
      home: const Directionality(textDirection: TextDirection.rtl, child: BotHome()),
    ));

String fp(double p) => p <= 0 ? '0' : p >= 1000 ? p.toStringAsFixed(2) : p >= 1 ? p.toStringAsFixed(4) : p.toStringAsFixed(7);

class Coin {
  final String sym, name;
  double price, chg, vol, rsi, ai, up;
  String side;
  Coin(this.sym, this.name, this.price, this.chg, this.vol, {this.rsi = 50, this.ai = 75, this.up = 50, this.side = 'LONG'});
  bool get skip => const {'USDTUSDT', 'USDCUSDT', 'FDUSDUSDT', 'DAIUSDT', 'USDEUSDT', 'PYUSDUSDT'}.contains(sym) || chg.abs() < 0.15;
  double get downProb => (100.0 - up).clamp(5.0, 95.0);
  String get dirLabel => side == 'LONG' ? 'صعود ${up.toStringAsFixed(1)}\%' : 'هبوط ${downProb.toStringAsFixed(1)}%';
}

class Pos {
  final String id, sym, side, tf;
  final double entry, lev, margin, sl;
  double target, peak;
  bool ext;
  Pos(this.id, this.sym, this.side, this.tf, this.entry, this.lev, this.margin,
      {this.sl = -50, this.target = 200, this.peak = 0, this.ext = false});
  double roi(double cur) => entry <= 0 || cur <= 0 ? 0 : (side == 'LONG' ? (cur - entry) / entry : (entry - cur) / entry) * lev * 100;
  double pnl(double cur) => (roi(cur) / 100) * margin;
  Map<String, dynamic> j() => {'id': id, 'sym': sym, 'side': side, 'tf': tf, 'entry': entry, 'lev': lev, 'margin': margin, 'sl': sl, 'target': target, 'peak': peak, 'ext': ext};
  factory Pos.f(Map m) => Pos('${m['id']}', '${m['sym']}', '${m['side']}', '${m['tf']}', (m['entry'] as num).toDouble(), (m['lev'] as num).toDouble(), (m['margin'] as num).toDouble(),
      sl: (m['sl'] as num?)?.toDouble() ?? -50, target: (m['target'] as num?)?.toDouble() ?? 200, peak: (m['peak'] as num?)?.toDouble() ?? 0, ext: m['ext'] == true);
}

class Hist {
  final String sym, side, reason;
  final double entry, exit, roi, pnl;
  final bool win;
  Hist(this.sym, this.side, this.entry, this.exit, this.roi, this.pnl, this.reason, this.win);
  Map<String, dynamic> j() => {'sym': sym, 'side': side, 'entry': entry, 'exit': exit, 'roi': roi, 'pnl': pnl, 'reason': reason, 'win': win};
  factory Hist.f(Map m) => Hist('${m['sym']}', '${m['side']}', (m['entry'] as num).toDouble(), (m['exit'] as num).toDouble(), (m['roi'] as num).toDouble(), (m['pnl'] as num).toDouble(), '${m['reason']}', m['win'] == true);
}

class BotHome extends StatefulWidget {
  const BotHome({super.key});
  @override
  State<BotHome> createState() => _BotHomeState();
}

class _BotHomeState extends State<BotHome> with WidgetsBindingObserver {
  final rng = Random();
  Timer? t1, t2;
  bool on = true, autoOpen = true, boost = true, online = false;
  String tf = '15m', q = '';
  double cap = 50, margin = 10, lev = 20, adapt = 0.85, recPool = 0;
  DateTime? lastAuto;

  final coins = <Coin>[
    Coin('BTCUSDT', 'Bitcoin', 88500, 2.5, 1e9), Coin('ETHUSDT', 'Ethereum', 3120, 1.7, 7e8),
    Coin('SOLUSDT', 'Solana', 145, -2.2, 5e8), Coin('BNBUSDT', 'BNB', 612, 1.8, 4e8),
    Coin('XRPUSDT', 'XRP', 1.42, -1.9, 4e8), Coin('PEPEUSDT', 'Pepe', 0.000014, 5.6, 4e8),
    Coin('DOGEUSDT', 'Dogecoin', 0.245, 3.1, 3e8), Coin('SUIUSDT', 'Sui', 3.45, 4.2, 3e8),
    Coin('UNIUSDT', 'Uniswap', 9.8, 2.2, 2e8), Coin('LDOUSDT', 'Lido DAO', 1.54, -1.8, 1.5e8),
    Coin('GRTUSDT', 'The Graph', 0.215, 2.4, 1.4e8), Coin('KAIAUSDT', 'Kaia', 0.168, 3.3, 1.5e8),
    Coin('SOSOUSDT', 'SoSoValue', 0.68, 4.7, 1.2e8), Coin('ZROUSDT', 'LayerZero', 3.92, 2.8, 1.8e8),
    Coin('AEROUSDT', 'Aerodrome', 1.18, 3.5, 1.3e8), Coin('SENTUSDT', 'Sentient', 0.048, 2.6, 1.1e8),
    Coin('JASMYUSDT', 'JasmyCoin', 0.0245, -2.1, 1.6e8), Coin('NEARUSDT', 'Near', 5.15, 2.7, 2e8),
    Coin('APTUSDT', 'Aptos', 9.85, 2.0, 1.9e8), Coin('LINKUSDT', 'Chainlink', 18.9, 2.1, 2.2e8),
  ];
  final pos = <Pos>[];
  final hist = <Hist>[];
  final notes = <String>['بدء البوت برأس مال 50\$ | ستوب -50% | هدف 200%+ يتضاعف لتعويض الستوب.'];

  File get _f => File('${Directory.systemTemp.path}/acp_lite.json');

  Future<void> save() async {
    try {
      await _f.writeAsString(jsonEncode({
        'on': on, 'autoOpen': autoOpen, 'boost': boost, 'tf': tf, 'cap': cap, 'margin': margin, 'lev': lev, 'adapt': adapt, 'recPool': recPool,
        'pos': pos.map((e) => e.j()).toList(), 'hist': hist.take(150).map((e) => e.j()).toList(), 'notes': notes.take(100).toList(),
      }), flush: true);
    } catch (_) {}
  }

  Future<void> load() async {
    try {
      if (!await _f.exists()) return;
      final d = jsonDecode(await _f.readAsString());
      if (d is! Map || !mounted) return;
      setState(() {
        on = d['on'] != false; autoOpen = d['autoOpen'] != false; boost = d['boost'] != false;
        tf = '${d['tf'] ?? '15m'}'; cap = (d['cap'] as num?)?.toDouble() ?? 50;
        margin = (d['margin'] as num?)?.toDouble() ?? 10; lev = (d['lev'] as num?)?.toDouble() ?? 20;
        adapt = (d['adapt'] as num?)?.toDouble() ?? 0.85; recPool = (d['recPool'] as num?)?.toDouble() ?? 0;
        if (d['pos'] is List) pos..clear()..addAll((d['pos'] as List).whereType().map((e) => Pos.f(e)));
        if (d['hist'] is List) hist..clear()..addAll((d['hist'] as List).whereType().map((e) => Hist.f(e)));
        if (d['notes'] is List && (d['notes'] as List).isNotEmpty) notes..clear()..addAll((d['notes'] as List).map((e) => '$e'));
        for (final c in coins) calc(c);
      });
    } catch (_) {}
  }

  void calc(Coin c) {
    if (c.skip) { c.up = 50; c.rsi = 50; c.ai = 50; c.side = 'LONG'; return; }
    final w = {'1m': 1.18, '5m': 1.08, '15m': 1.0, '30m': 0.94, '60m': 0.88}[tf] ?? 1.0;
    c.up = double.parse((52 + c.chg * 3.3 * w * adapt).clamp(15, 94).toStringAsFixed(1));
    c.rsi = double.parse((50 + c.chg * 2.4 * w).clamp(22, 79).toStringAsFixed(1));
    c.side = c.up >= 55 ? 'LONG' : (c.up <= 45 ? 'SHORT' : (c.chg >= 0 ? 'LONG' : 'SHORT'));
    c.ai = double.parse((58 + (c.up - 50).abs() * 1.4 + min(16, c.vol / 9e7)).clamp(54, 96).toStringAsFixed(1));
  }

  Future<void> syncMarket() async {
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await hc.getUrl(Uri.parse('https://fapi.binance.com/fapi/v1/ticker/24hr'));
      final res = await req.close();
      if (res.statusCode == 200 && mounted) {
        final arr = jsonDecode(await res.transform(utf8.decoder).join());
        if (arr is List) {
          final map = {for (final c in coins) c.sym: c};
          final extra = <Coin>[];
          for (final it in arr) {
            if (it is! Map) continue;
            final s = '${it['s'] ?? ''}';
            if (!s.endsWith('USDT')) continue;
            final p = double.tryParse('${it['c'] ?? ''}') ?? 0;
            final ch = double.tryParse('${it['P'] ?? ''}') ?? 0;
            final v = double.tryParse('${it['q'] ?? ''}') ?? 0;
            if (p <= 0) continue;
            if (map[s] != null) {
              map[s]!..price = p..chg = ch..vol = v;
              calc(map[s]!);
            } else if (v >= 2e7 && coins.length + extra.length < 100) {
              final nc = Coin(s, s.replaceAll('USDT', ''), p, ch, v);
              calc(nc);
              if (!nc.skip) extra.add(nc);
            }
          }
          setState(() { online = true; coins.addAll(extra); });
        }
      }
    } catch (_) {
      if (mounted) setState(() => online = false);
    } finally {
      hc.close(force: true);
    }
  }

  void openPos(Coin c, {bool auto = false}) {
    final m = min(margin, cap);
    if (m < 1) return;
    setState(() => pos.insert(0, Pos('${DateTime.now().microsecondsSinceEpoch}', c.sym, c.side, tf, c.price, lev, m, target: recPool > 0 ? 220 : 200)));
    if (auto) notes.insert(0, '🤖 فتح تلقائي ${c.sym} (${c.side}) AI ${c.ai}\% @ \$${fp(c.price)}');
    save();
  }

  void closePos(Pos p, String reason) {
    final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
    final exP = c.price;
    double r = p.roi(exP);
    if (reason.contains('-50%')) r = max(r, p.sl);
    final pnl = (r / 100) * p.margin;
    setState(() {
      pos.removeWhere((e) => e.id == p.id);
      cap = max(0, cap + pnl);
      if (pnl > 0) {
        recPool = max(0, recPool - pnl);
        adapt = (adapt + 0.02).clamp(0.4, 1.5);
        notes.insert(0, '✅ ربح ${p.sym} +${pnl.toStringAsFixed(2)}\$ (${r.toStringAsFixed(1)}\%) \vert{} رأس المال: ${cap.toStringAsFixed(2)}\$');
      } else {
        recPool += pnl.abs();
        adapt = (adapt - 0.03).clamp(0.4, 1.5);
        notes.insert(0, '❌ ستوب ${p.sym} ${pnl.toStringAsFixed(2)}\$ \vert{} تعويض: ${recPool.toStringAsFixed(2)}\$');
      }
      hist.insert(0, Hist(p.sym, p.side, p.entry, exP, r, pnl, reason, pnl > 0));
    });
    save();
  }

  void cycle() {
    if (!on || !mounted) return;
    setState(() {
      for (final c in coins) {
        if (c.skip || c.price <= 0) continue;
        if (!online) {
          c.price = max(1e-8, c.price * (1 + (rng.nextDouble() - 0.48) * 0.004 + ((c.up - 50) / 50) * 0.001));
        }
        calc(c);
      }
      final toClose = <MapEntry<Pos, String>>[];
      for (final p in pos) {
        final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
        final r = p.roi(c.price);
        if (r > p.peak) p.peak = r;
        if (r <= p.sl) { toClose.add(MapEntry(p, 'ستوب (-50%)')); continue; }
        if (boost && r >= p.target * 0.9) { p.target = (p.target * (recPool > 0 ? 1.5 : 1.25)).clamp(200, 1200); p.ext = true; }
        if (p.ext && p.peak >= 200 && p.peak - r >= 25) toClose.add(MapEntry(p, 'ربح مضاعف'));
      }
      for (final e in toClose) closePos(e.key, e.value);

      final now = DateTime.now();
      if (autoOpen && pos.length < 6 && (lastAuto == null || now.difference(lastAuto!).inSeconds >= 8)) {
        final top = coins.where((c) => !c.skip && c.ai >= 78 && !pos.any((p) => p.sym == c.sym)).toList()
          ..sort((a, b) => b.ai.compareTo(a.ai));
        if (top.isNotEmpty && min(margin, cap) >= 1) { lastAuto = now; openPos(top.first, auto: true); }
      }
    });
    save();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    for (final c in coins) calc(c);
    load().then((_) { syncMarket(); cycle(); });
    t1 = Timer.periodic(const Duration(seconds: 7), (_) { if (on) syncMarket(); });
    t2 = Timer.periodic(const Duration(seconds: 3), (_) => cycle());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) { save(); if (s == AppLifecycleState.resumed) load().then


cd ~/crypto-futures-app && cat << 'EOF' > lib/main.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';

void main() => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: const Color(0xFF0B0E11)),
      home: const Directionality(textDirection: TextDirection.rtl, child: BotHome()),
    ));

String fp(double p) => p <= 0 ? '0' : p >= 1000 ? p.toStringAsFixed(2) : p >= 1 ? p.toStringAsFixed(4) : p.toStringAsFixed(7);

class Coin {
  final String sym, name;
  double price, chg, vol, rsi, ai, up;
  String side;
  Coin(this.sym, this.name, this.price, this.chg, this.vol, {this.rsi = 50, this.ai = 75, this.up = 50, this.side = 'LONG'});
  bool get skip => const {'USDTUSDT', 'USDCUSDT', 'FDUSDUSDT', 'DAIUSDT', 'USDEUSDT', 'PYUSDUSDT'}.contains(sym) || chg.abs() < 0.15;
  double get downProb => (100.0 - up).clamp(5.0, 95.0);
  String get dirLabel => side == 'LONG' ? 'صعود ${up.toStringAsFixed(1)}%' : 'هبوط ${downProb.toStringAsFixed(1)}%';
}

class Pos {
  final String id, sym, side, tf;
  final double entry, lev, margin, sl;
  double target, peak;
  bool ext;
  Pos(this.id, this.sym, this.side, this.tf, this.entry, this.lev, this.margin,
      {this.sl = -50, this.target = 200, this.peak = 0, this.ext = false});
  double roi(double cur) => entry <= 0 || cur <= 0 ? 0 : (side == 'LONG' ? (cur - entry) / entry : (entry - cur) / entry) * lev * 100;
  double pnl(double cur) => (roi(cur) / 100) * margin;
  Map<String, dynamic> j() => {'id': id, 'sym': sym, 'side': side, 'tf': tf, 'entry': entry, 'lev': lev, 'margin': margin, 'sl': sl, 'target': target, 'peak': peak, 'ext': ext};
  factory Pos.f(Map m) => Pos('${m['id']}', '${m['sym']}', '${m['side']}', '${m['tf']}', (m['entry'] as num).toDouble(), (m['lev'] as num).toDouble(), (m['margin'] as num).toDouble(),
      sl: (m['sl'] as num?)?.toDouble() ?? -50, target: (m['target'] as num?)?.toDouble() ?? 200, peak: (m['peak'] as num?)?.toDouble() ?? 0, ext: m['ext'] == true);
}

class Hist {
  final String sym, side, reason;
  final double entry, exit, roi, pnl;
  final bool win;
  Hist(this.sym, this.side, this.entry, this.exit, this.roi, this.pnl, this.reason, this.win);
  Map<String, dynamic> j() => {'sym': sym, 'side': side, 'entry': entry, 'exit': exit, 'roi': roi, 'pnl': pnl, 'reason': reason, 'win': win};
  factory Hist.f(Map m) => Hist('${m['sym']}', '${m['side']}', (m['entry'] as num).toDouble(), (m['exit'] as num).toDouble(), (m['roi'] as num).toDouble(), (m['pnl'] as num).toDouble(), '${m['reason']}', m['win'] == true);
}

class BotHome extends StatefulWidget {
  const BotHome({super.key});
  @override
  State<BotHome> createState() => _BotHomeState();
}

class _BotHomeState extends State<BotHome> with WidgetsBindingObserver {
  final rng = Random();
  Timer? t1, t2;
  bool on = true, autoOpen = true, boost = true, online = false;
  String tf = '15m', q = '';
  double cap = 50, margin = 10, lev = 20, adapt = 0.85, recPool = 0;
  DateTime? lastAuto;

  final coins = <Coin>[
    Coin('BTCUSDT', 'Bitcoin', 88500, 2.5, 1e9), Coin('ETHUSDT', 'Ethereum', 3120, 1.7, 7e8),
    Coin('SOLUSDT', 'Solana', 145, -2.2, 5e8), Coin('BNBUSDT', 'BNB', 612, 1.8, 4e8),
    Coin('XRPUSDT', 'XRP', 1.42, -1.9, 4e8), Coin('PEPEUSDT', 'Pepe', 0.000014, 5.6, 4e8),
    Coin('DOGEUSDT', 'Dogecoin', 0.245, 3.1, 3e8), Coin('SUIUSDT', 'Sui', 3.45, 4.2, 3e8),
    Coin('UNIUSDT', 'Uniswap', 9.8, 2.2, 2e8), Coin('LDOUSDT', 'Lido DAO', 1.54, -1.8, 1.5e8),
    Coin('GRTUSDT', 'The Graph', 0.215, 2.4, 1.4e8), Coin('KAIAUSDT', 'Kaia', 0.168, 3.3, 1.5e8),
    Coin('SOSOUSDT', 'SoSoValue', 0.68, 4.7, 1.2e8), Coin('ZROUSDT', 'LayerZero', 3.92, 2.8, 1.8e8),
    Coin('AEROUSDT', 'Aerodrome', 1.18, 3.5, 1.3e8), Coin('SENTUSDT', 'Sentient', 0.048, 2.6, 1.1e8),
    Coin('JASMYUSDT', 'JasmyCoin', 0.0245, -2.1, 1.6e8), Coin('NEARUSDT', 'Near', 5.15, 2.7, 2e8),
    Coin('APTUSDT', 'Aptos', 9.85, 2.0, 1.9e8), Coin('LINKUSDT', 'Chainlink', 18.9, 2.1, 2.2e8),
  ];
  final pos = <Pos>[];
  final hist = <Hist>[];
  final notes = <String>['بدء البوت برأس مال 50\$ | ستوب -50% | هدف 200%+ يتضاعف لتعويض الستوب.'];

  File get _f => File('${Directory.systemTemp.path}/acp_lite.json');

  Future<void> save() async {
    try {
      await _f.writeAsString(jsonEncode({
        'on': on, 'autoOpen': autoOpen, 'boost': boost, 'tf': tf, 'cap': cap, 'margin': margin, 'lev': lev, 'adapt': adapt, 'recPool': recPool,
        'pos': pos.map((e) => e.j()).toList(), 'hist': hist.take(150).map((e) => e.j()).toList(), 'notes': notes.take(100).toList(),
      }), flush: true);
    } catch (_) {}
  }

  Future<void> load() async {
    try {
      if (!await _f.exists()) return;
      final d = jsonDecode(await _f.readAsString());
      if (d is! Map || !mounted) return;
      setState(() {
        on = d['on'] != false; autoOpen = d['autoOpen'] != false; boost = d['boost'] != false;
        tf = '${d['tf'] ?? '15m'}'; cap = (d['cap'] as num?)?.toDouble() ?? 50;
        margin = (d['margin'] as num?)?.toDouble() ?? 10; lev = (d['lev'] as num?)?.toDouble() ?? 20;
        adapt = (d['adapt'] as num?)?.toDouble() ?? 0.85; recPool = (d['recPool'] as num?)?.toDouble() ?? 0;
        if (d['pos'] is List) pos..clear()..addAll((d['pos'] as List).whereType().map((e) => Pos.f(e)));
        if (d['hist'] is List) hist..clear()..addAll((d['hist'] as List).whereType().map((e) => Hist.f(e)));
        if (d['notes'] is List && (d['notes'] as List).isNotEmpty) notes..clear()..addAll((d['notes'] as List).map((e) => '$e'));
        for (final c in coins) calc(c);
      });
    } catch (_) {}
  }

  void calc(Coin c) {
    if (c.skip) { c.up = 50; c.rsi = 50; c.ai = 50; c.side = 'LONG'; return; }
    final w = {'1m': 1.18, '5m': 1.08, '15m': 1.0, '30m': 0.94, '60m': 0.88}[tf] ?? 1.0;
    c.up = double.parse((52 + c.chg * 3.3 * w * adapt).clamp(15, 94).toStringAsFixed(1));
    c.rsi = double.parse((50 + c.chg * 2.4 * w).clamp(22, 79).toStringAsFixed(1));
    c.side = c.up >= 55 ? 'LONG' : (c.up <= 45 ? 'SHORT' : (c.chg >= 0 ? 'LONG' : 'SHORT'));
    c.ai = double.parse((58 + (c.up - 50).abs() * 1.4 + min(16, c.vol / 9e7)).clamp(54, 96).toStringAsFixed(1));
  }

  Future<void> syncMarket() async {
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await hc.getUrl(Uri.parse('https://fapi.binance.com/fapi/v1/ticker/24hr'));
      final res = await req.close();
      if (res.statusCode == 200 && mounted) {
        final arr = jsonDecode(await res.transform(utf8.decoder).join());
        if (arr is List) {
          final map = {for (final c in coins) c.sym: c};
          final extra = <Coin>[];
          for (final it in arr) {
            if (it is! Map) continue;
            final s = '${it['s'] ?? ''}';
            if (!s.endsWith('USDT')) continue;
            final p = double.tryParse('${it['c'] ?? ''}') ?? 0;
            final ch = double.tryParse('${it['P'] ?? ''}') ?? 0;
            final v = double.tryParse('${it['q'] ?? ''}') ?? 0;
            if (p <= 0) continue;
            if (map[s] != null) {
              map[s]!..price = p..chg = ch..vol = v;
              calc(map[s]!);
            } else if (v >= 2e7 && coins.length + extra.length < 100) {
              final nc = Coin(s, s.replaceAll('USDT', ''), p, ch, v);
              calc(nc);
              if (!nc.skip) extra.add(nc);
            }
          }
          setState(() { online = true; coins.addAll(extra); });
        }
      }
    } catch (_) {
      if (mounted) setState(() => online = false);
    } finally {
      hc.close(force: true);
    }
  }

  void openPos(Coin c, {bool auto = false}) {
    final m = min(margin, cap);
    if (m < 1) return;
    setState(() => pos.insert(0, Pos('${DateTime.now().microsecondsSinceEpoch}', c.sym, c.side, tf, c.price, lev, m, target: recPool > 0 ? 220 : 200)));
    if (auto) notes.insert(0, '🤖 فتح تلقائي ${c.sym} (${c.side}) AI ${c.ai}% @ \$${fp(c.price)}');
    save();
  }

  void closePos(Pos p, String reason) {
    final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
    final exP = c.price;
    double r = p.roi(exP);
    if (reason.contains('-50%')) r = max(r, p.sl);
    final pnl = (r / 100) * p.margin;
    setState(() {
      pos.removeWhere((e) => e.id == p.id);
      cap = max(0, cap + pnl);
      if (pnl > 0) {
        recPool = max(0, recPool - pnl);
        adapt = (adapt + 0.02).clamp(0.4, 1.5);
        notes.insert(0, '✅ ربح ${p.sym} +${pnl.toStringAsFixed(2)}\$ (${r.toStringAsFixed(1)}%) | رأس المال: ${cap.toStringAsFixed(2)}\$');
      } else {
        recPool += pnl.abs();
        adapt = (adapt - 0.03).clamp(0.4, 1.5);
        notes.insert(0, '❌ ستوب ${p.sym} ${pnl.toStringAsFixed(2)}\$ | تعويض: ${recPool.toStringAsFixed(2)}\$');
      }
      hist.insert(0, Hist(p.sym, p.side, p.entry, exP, r, pnl, reason, pnl > 0));
    });
    save();
  }

  void cycle() {
    if (!on || !mounted) return;
    setState(() {
      for (final c in coins) {
        if (c.skip || c.price <= 0) continue;
        if (!online) {
          c.price = max(1e-8, c.price * (1 + (rng.nextDouble() - 0.48) * 0.004 + ((c.up - 50) / 50) * 0.001));
        }
        calc(c);
      }
      final toClose = <MapEntry<Pos, String>>[];
      for (final p in pos) {
        final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
        final r = p.roi(c.price);
        if (r > p.peak) p.peak = r;
        if (r <= p.sl) { toClose.add(MapEntry(p, 'ستوب (-50%)')); continue; }
        if (boost && r >= p.target * 0.9) { p.target = (p.target * (recPool > 0 ? 1.5 : 1.25)).clamp(200, 1200); p.ext = true; }
        if (p.ext && p.peak >= 200 && p.peak - r >= 25) toClose.add(MapEntry(p, 'ربح مضاعف'));
      }
      for (final e in toClose) closePos(e.key, e.value);

      final now = DateTime.now();
      if (autoOpen && pos.length < 6 && (lastAuto == null || now.difference(lastAuto!).inSeconds >= 8)) {
        final top = coins.where((c) => !c.skip && c.ai >= 78 && !pos.any((p) => p.sym == c.sym)).toList()
          ..sort((a, b) => b.ai.compareTo(a.ai));
        if (top.isNotEmpty && min(margin, cap) >= 1) { lastAuto = now; openPos(top.first, auto: true); }
      }
    });
    save();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    for (final c in coins) calc(c);
    load().then((_) { syncMarket(); cycle(); });
    t1 = Timer.periodic(const Duration(seconds: 7), (_) { if (on) syncMarket(); });
    t2 = Timer.periodic(const Duration(seconds: 3), (_) => cycle());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) { save(); if (s == AppLifecycleState.resumed) load().then((_) { syncMarket(); cycle(); }); }

  @override
  void dispose() { save(); WidgetsBinding.instance.removeObserver(this); t1?.cancel(); t2?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final list = coins.where((c) => !c.skip && (q.isEmpty || c.sym.toLowerCase().contains(q.toLowerCase()) || c.name.toLowerCase().contains(q.toLowerCase()))).toList()
      ..sort((a, b) => b.ai.compareTo(a.ai));

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text('Ayman Crypto Pro | ${cap.toStringAsFixed(2)}\$ | ${online ? "LIVE" : "AI"}', style: const TextStyle(fontSize: 13)),
          actions: [
            IconButton(icon: Icon(Icons.smart_toy, color: autoOpen ? Colors.greenAccent : Colors.white38), onPressed: () { setState(() => autoOpen = !autoOpen); save(); }),
            Switch(value: on, activeColor: Colors.greenAccent, onChanged: (v) { setState(() => on = v); save(); }),
          ],
          bottom: TabBar(tabs: [const Tab(text: 'السوق'), Tab(text: 'صفقاتي (${pos.length})'), const Tab(text: 'التعلم والإعداد')]),
        ),
        body: TabBarView(children: [
          Column(children: [
            Padding(padding: const EdgeInsets.all(8), child: TextField(decoration: const InputDecoration(hintText: 'بحث عملة...', isDense: true, border: OutlineInputBorder()), onChanged: (v) => setState(() => q = v))),
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: ['1m', '5m', '15m', '30m', '60m'].map((x) => Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: ChoiceChip(label: Text(x), selected: tf == x, onSelected: (_) { setState(() { tf = x; for (final c in coins) calc(c); }); save(); }))).toList())),
            Expanded(child: ListView.builder(itemCount: list.length, itemBuilder: (_, i) {
              final c = list[i];
              final isLong = c.side == 'LONG';
              return ListTile(
                dense: true,
                leading: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: isLong ? Colors.green[700] : Colors.red[700], padding: const EdgeInsets.symmetric(horizontal: 8)),
                  onPressed: () => openPos(c),
                  child: Text('${c.side} $tf', style: const TextStyle(fontSize: 10, color: Colors.white)),
                ),
                title: Row(children: [
                  Expanded(child: Text('${c.name} (${c.sym})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                  Text(c.dirLabel, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: isLong ? Colors.greenAccent : Colors.redAccent)),
                ]),
                subtitle: Text('\$${fp(c.price)} | 24h: ${c.chg.toStringAsFixed(1)}% | AI: ${c.ai}% | RSI: ${c.rsi}', style: const TextStyle(fontSize: 10.5)),
              );
            })),
          ]),
          ListView(children: [
            ...pos.map((p) {
              final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
              final r = p.roi(c.price);
              final prog = ((r / p.target) * 100).clamp(0.0, 100.0) / 100;
              return Card(margin: const EdgeInsets.all(6), child: ListTile(
                title: Text('${p.sym} • ${p.side} (${r >= 0 ? "+" : ""}${r.toStringAsFixed(1)}% | ${p.pnl(c.price).toStringAsFixed(2)}\$)', style: TextStyle(fontSize: 12, color: r >= 0 ? Colors.greenAccent : Colors.redAccent)),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('دخول \$${fp(p.entry)} -> وصل \$${fp(c.price)} | هدف +${p.target.toStringAsFixed(0)}%${p.ext ? " ⚡" : ""} | ستوب -50%', style: const TextStyle(fontSize: 10.5)),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(value: prog, color: r >= 0 ? Colors.greenAccent : Colors.redAccent),
                ]),
                trailing: IconButton(icon: const Icon(Icons.close, color: Colors.redAccent), onPressed: () => closePos(p, 'يدوي')),
              ));
            }),
            ...hist.map((h) => ListTile(dense: true, title: Text('${h.sym} ${h.side} (${h.reason}) • ${h.pnl.toStringAsFixed(2)}\$'), subtitle: Text('دخول \$${fp(h.entry)} -> خروج \$${fp(h.exit)} (${h.roi.toStringAsFixed(1)}%)'))),
          ]),
          ListView(padding: const EdgeInsets.all(10), children: [
            SwitchListTile(title: const Text('فتح تلقائي للصفقات'), value: autoOpen, onChanged: (v) { setState(() => autoOpen = v); save(); }),
            SwitchListTile(title: const Text('مضاعفة الهدف لتعويض الستوب'), value: boost, onChanged: (v) { setState(() => boost = v); save(); }),
            Text('الرافعة: ${lev.toInt()}x | التكيف: ${adapt.toStringAsFixed(2)}x | تعويض الستوب: ${recPool.toStringAsFixed(2)}\$'),
            Slider(value: lev, min: 5, max: 100, onChanged: (v) { setState(() => lev = v); save(); }),
            const Divider(),
            ...notes.map((n) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text(n, style: const TextStyle(fontSize: 11.5)))),
          ]),
        ]),
      ),
    );
  }
}
