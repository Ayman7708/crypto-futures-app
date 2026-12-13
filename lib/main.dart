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

String fp(double p) => p <= 0
    ? '0'
    : p >= 1000
        ? p.toStringAsFixed(2)
        : p >= 1
            ? p.toStringAsFixed(4)
            : p.toStringAsFixed(7);

class Coin {
  final String sym, name, cgId, ccId;
  double price, prevPrice, chg, vol, rsi, emaDiff, ai, up;
  String side;
  bool scalpOk, sideRange;
  Coin(this.sym, this.name, this.price, this.chg, this.vol,
      {this.cgId = '',
      this.ccId = '',
      this.prevPrice = 0,
      this.rsi = 50,
      this.emaDiff = 0,
      this.ai = 75,
      this.up = 50,
      this.side = 'LONG',
      this.scalpOk = false,
      this.sideRange = false});
  double get downProb => (100.0 - up).clamp(5.0, 95.0);
  String get dirLabel =>
      side == 'LONG' ? 'صعود ${up.toStringAsFixed(1)}\%' : 'هبوط ${downProb.toStringAsFixed(1)}%';
}

class Pos {
  final String id, sym, side, tf;
  double entry, margin, sl, target, peak, lockFloor;
  final double lev;
  int legs;
  bool ext, locked;
  Pos(this.id, this.sym, this.side, this.tf, this.entry, this.lev, this.margin,
      {this.legs = 1,
      this.sl = -50,
      this.target = 200,
      this.peak = 0,
      this.lockFloor = -50,
      this.ext = false,
      this.locked = false});
  double roi(double cur) => entry <= 0 || cur <= 0
      ? 0
      : (side == 'LONG' ? (cur - entry) / entry : (entry - cur) / entry) * lev * 100;
  double pnl(double cur) => (roi(cur) / 100) * margin;
  double priceAtRoi(double r) {
    final move = (r / 100) / max(1.0, lev);
    return max(1e-8, side == 'LONG' ? entry * (1 + move) : entry * (1 - move));
  }

  Map<String, dynamic> j() => {
        'id': id,
        'sym': sym,
        'side': side,
        'tf': tf,
        'entry': entry,
        'lev': lev,
        'margin': margin,
        'legs': legs,
        'sl': sl,
        'target': target,
        'peak': peak,
        'lockFloor': lockFloor,
        'ext': ext,
        'locked': locked,
      };
  factory Pos.f(Map m) => Pos(
        '${m['id']}',
        '${m['sym']}',
        '${m['side']}',
        '${m['tf']}',
        (m['entry'] as num).toDouble(),
        (m['lev'] as num).toDouble(),
        (m['margin'] as num).toDouble(),
        legs: (m['legs'] as num?)?.toInt() ?? 1,
        sl: (m['sl'] as num?)?.toDouble() ?? -50,
        target: (m['target'] as num?)?.toDouble() ?? 200,
        peak: (m['peak'] as num?)?.toDouble() ?? 0,
        lockFloor: (m['lockFloor'] as num?)?.toDouble() ?? -50,
        ext: m['ext'] == true,
        locked: m['locked'] == true,
      );
}

class Hist {
  final String sym, side, reason;
  final double entry, exit, roi, pnl;
  final bool win;
  Hist(this.sym, this.side, this.entry, this.exit, this.roi, this.pnl, this.reason, this.win);
  Map<String, dynamic> j() => {
        'sym': sym,
        'side': side,
        'entry': entry,
        'exit': exit,
        'roi': roi,
        'pnl': pnl,
        'reason': reason,
        'win': win,
      };
  factory Hist.f(Map m) => Hist(
        '${m['sym']}',
        '${m['side']}',
        (m['entry'] as num).toDouble(),
        (m['exit'] as num).toDouble(),
        (m['roi'] as num).toDouble(),
        (m['pnl'] as num).toDouble(),
        '${m['reason']}',
        m['win'] == true,
      );
}

class BotHome extends StatefulWidget {
  const BotHome({super.key});
  @override
  State<BotHome> createState() => _BotHomeState();
}

class _BotHomeState extends State<BotHome> with WidgetsBindingObserver {
  final rng = Random();
  Timer? t1, t2;
  bool on = true, autoOpen = true, boost = true, online = false, syncing = false;
  String tf = '15m', q = '', sortBy = 'ai', srcLabel = 'SIM';
  double cap = 50, lev = 50, adapt = 0.85, recPool = 0;
  int lossStreak = 0, wins = 0, losses = 0;
  DateTime? lastAuto, lastSync;

  final coins = <Coin>[
    Coin('BTCUSDT', 'Bitcoin', 88500, 2.5, 1e9, cgId: 'bitcoin', ccId: 'bitcoin'),
    Coin('ETHUSDT', 'Ethereum', 3120, 1.7, 7e8, cgId: 'ethereum', ccId: 'ethereum'),
    Coin('SOLUSDT', 'Solana', 145, -2.2, 5e8, cgId: 'solana', ccId: 'solana'),
    Coin('BNBUSDT', 'BNB', 612, 1.8, 4e8, cgId: 'binancecoin', ccId: 'bnb'),
    Coin('XRPUSDT', 'XRP', 1.42, -1.9, 4e8, cgId: 'ripple', ccId: 'xrp'),
    Coin('PEPEUSDT', 'Pepe', 0.000014, 5.6, 4e8, cgId: 'pepe', ccId: 'pepe'),
    Coin('DOGEUSDT', 'Dogecoin', 0.245, 3.1, 3e8, cgId: 'dogecoin', ccId: 'dogecoin'),
    Coin('SUIUSDT', 'Sui', 3.45, 4.2, 3e8, cgId: 'sui', ccId: 'sui'),
    Coin('UNIUSDT', 'Uniswap', 9.8, 2.2, 2e8, cgId: 'uniswap', ccId: 'uniswap'),
    Coin('LDOUSDT', 'Lido DAO', 1.54, -1.8, 1.5e8, cgId: 'lido-dao', ccId: 'lido-dao'),
    Coin('GRTUSDT', 'The Graph', 0.215, 2.4, 1.4e8, cgId: 'the-graph', ccId: 'the-graph'),
    Coin('KAIAUSDT', 'Kaia', 0.168, 3.3, 1.5e8, cgId: 'kaia', ccId: 'kaia'),
    Coin('SOSOUSDT', 'SoSoValue', 0.68, 4.7, 1.2e8, cgId: 'sosovalue', ccId: 'sosovalue'),
    Coin('ZROUSDT', 'LayerZero', 3.92, 2.8, 1.8e8, cgId: 'layerzero', ccId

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

String fp(double p) => p <= 0
    ? '0'
    : p >= 1000
        ? p.toStringAsFixed(2)
        : p >= 1
            ? p.toStringAsFixed(4)
            : p.toStringAsFixed(7);

class Coin {
  final String sym, name, cgId, ccId;
  double price, prevPrice, chg, vol, rsi, emaDiff, ai, up;
  String side;
  bool scalpOk, sideRange;
  Coin(this.sym, this.name, this.price, this.chg, this.vol,
      {this.cgId = '',
      this.ccId = '',
      this.prevPrice = 0,
      this.rsi = 50,
      this.emaDiff = 0,
      this.ai = 75,
      this.up = 50,
      this.side = 'LONG',
      this.scalpOk = false,
      this.sideRange = false});
  double get downProb => (100.0 - up).clamp(5.0, 95.0);
  String get dirLabel =>
      side == 'LONG' ? 'صعود ${up.toStringAsFixed(1)}%' : 'هبوط ${downProb.toStringAsFixed(1)}%';
}

class Pos {
  final String id, sym, side, tf;
  double entry, margin, sl, target, peak, lockFloor;
  final double lev;
  int legs;
  bool ext, locked;
  Pos(this.id, this.sym, this.side, this.tf, this.entry, this.lev, this.margin,
      {this.legs = 1,
      this.sl = -50,
      this.target = 200,
      this.peak = 0,
      this.lockFloor = -50,
      this.ext = false,
      this.locked = false});
  double roi(double cur) => entry <= 0 || cur <= 0
      ? 0
      : (side == 'LONG' ? (cur - entry) / entry : (entry - cur) / entry) * lev * 100;
  double pnl(double cur) => (roi(cur) / 100) * margin;
  double priceAtRoi(double r) {
    final move = (r / 100) / max(1.0, lev);
    return max(1e-8, side == 'LONG' ? entry * (1 + move) : entry * (1 - move));
  }

  Map<String, dynamic> j() => {
        'id': id,
        'sym': sym,
        'side': side,
        'tf': tf,
        'entry': entry,
        'lev': lev,
        'margin': margin,
        'legs': legs,
        'sl': sl,
        'target': target,
        'peak': peak,
        'lockFloor': lockFloor,
        'ext': ext,
        'locked': locked,
      };
  factory Pos.f(Map m) => Pos(
        '${m['id']}',
        '${m['sym']}',
        '${m['side']}',
        '${m['tf']}',
        (m['entry'] as num).toDouble(),
        (m['lev'] as num).toDouble(),
        (m['margin'] as num).toDouble(),
        legs: (m['legs'] as num?)?.toInt() ?? 1,
        sl: (m['sl'] as num?)?.toDouble() ?? -50,
        target: (m['target'] as num?)?.toDouble() ?? 200,
        peak: (m['peak'] as num?)?.toDouble() ?? 0,
        lockFloor: (m['lockFloor'] as num?)?.toDouble() ?? -50,
        ext: m['ext'] == true,
        locked: m['locked'] == true,
      );
}

class Hist {
  final String sym, side, reason;
  final double entry, exit, roi, pnl;
  final bool win;
  Hist(this.sym, this.side, this.entry, this.exit, this.roi, this.pnl, this.reason, this.win);
  Map<String, dynamic> j() => {
        'sym': sym,
        'side': side,
        'entry': entry,
        'exit': exit,
        'roi': roi,
        'pnl': pnl,
        'reason': reason,
        'win': win,
      };
  factory Hist.f(Map m) => Hist(
        '${m['sym']}',
        '${m['side']}',
        (m['entry'] as num).toDouble(),
        (m['exit'] as num).toDouble(),
        (m['roi'] as num).toDouble(),
        (m['pnl'] as num).toDouble(),
        '${m['reason']}',
        m['win'] == true,
      );
}

class BotHome extends StatefulWidget {
  const BotHome({super.key});
  @override
  State<BotHome> createState() => _BotHomeState();
}

class _BotHomeState extends State<BotHome> with WidgetsBindingObserver {
  final rng = Random();
  Timer? t1, t2;
  bool on = true, autoOpen = true, boost = true, online = false, syncing = false;
  String tf = '15m', q = '', sortBy = 'ai', srcLabel = 'SIM';
  double cap = 50, lev = 50, adapt = 0.85, recPool = 0;
  int lossStreak = 0, wins = 0, losses = 0;
  DateTime? lastAuto, lastSync;

  final coins = <Coin>[
    Coin('BTCUSDT', 'Bitcoin', 88500, 2.5, 1e9, cgId: 'bitcoin', ccId: 'bitcoin'),
    Coin('ETHUSDT', 'Ethereum', 3120, 1.7, 7e8, cgId: 'ethereum', ccId: 'ethereum'),
    Coin('SOLUSDT', 'Solana', 145, -2.2, 5e8, cgId: 'solana', ccId: 'solana'),
    Coin('BNBUSDT', 'BNB', 612, 1.8, 4e8, cgId: 'binancecoin', ccId: 'bnb'),
    Coin('XRPUSDT', 'XRP', 1.42, -1.9, 4e8, cgId: 'ripple', ccId: 'xrp'),
    Coin('PEPEUSDT', 'Pepe', 0.000014, 5.6, 4e8, cgId: 'pepe', ccId: 'pepe'),
    Coin('DOGEUSDT', 'Dogecoin', 0.245, 3.1, 3e8, cgId: 'dogecoin', ccId: 'dogecoin'),
    Coin('SUIUSDT', 'Sui', 3.45, 4.2, 3e8, cgId: 'sui', ccId: 'sui'),
    Coin('UNIUSDT', 'Uniswap', 9.8, 2.2, 2e8, cgId: 'uniswap', ccId: 'uniswap'),
    Coin('LDOUSDT', 'Lido DAO', 1.54, -1.8, 1.5e8, cgId: 'lido-dao', ccId: 'lido-dao'),
    Coin('GRTUSDT', 'The Graph', 0.215, 2.4, 1.4e8, cgId: 'the-graph', ccId: 'the-graph'),
    Coin('KAIAUSDT', 'Kaia', 0.168, 3.3, 1.5e8, cgId: 'kaia', ccId: 'kaia'),
    Coin('SOSOUSDT', 'SoSoValue', 0.68, 4.7, 1.2e8, cgId: 'sosovalue', ccId: 'sosovalue'),
    Coin('ZROUSDT', 'LayerZero', 3.92, 2.8, 1.8e8, cgId: 'layerzero', ccId: 'layerzero'),
    Coin('AEROUSDT', 'Aerodrome', 1.18, 3.5, 1.3e8, cgId: 'aerodrome-finance', ccId: 'aerodrome-finance'),
    Coin('SENTUSDT', 'Sentient', 0.02628, 2.6, 1.1e8, cgId: 'sentient', ccId: 'sentient'),
    Coin('JASMYUSDT', 'JasmyCoin', 0.0245, -2.1, 1.6e8, cgId: 'jasmycoin', ccId: 'jasmy'),
    Coin('NEARUSDT', 'Near', 5.15, 2.7, 2e8, cgId: 'near', ccId: 'near-protocol'),
    Coin('APTUSDT', 'Aptos', 9.85, 2.0, 1.9e8, cgId: 'aptos', ccId: 'aptos'),
    Coin('LINKUSDT', 'Chainlink', 18.9, 2.1, 2.2e8, cgId: 'chainlink', ccId: 'chainlink'),
  ];
  final pos = <Pos>[];
  final hist = <Hist>[];
  final notes = <String>[
    'بدء البوت برأس مال 50\$ | ستوب -50% | هدف 200%+ يتضاعف لتعويض الستوب.'
  ];

  File get _f => File('${Directory.systemTemp.path}/acp_pro_v5.json');

  String get adaptState => adapt < 0.7 ? 'متحفظ' : (adapt > 1.05 ? 'نشط' : 'متوازن');
  String get healthState => recPool > 0.01
      ? 'وضع تعويض خسائر (${recPool.toStringAsFixed(2)}\$)'
      : 'وضع تثبيت وتنمية الأرباح';

  double _tfWeight(String frame) =>
      const {'1m': 1.22, '5m': 1.12, '15m': 1.0, '30m': 0.92, '60m': 0.85}[frame] ?? 1.0;

  String _nextTf(String frame) {
    const order = ['1m', '5m', '15m', '30m', '60m'];
    final i = order.indexOf(frame);
    return i >= 0 && i + 1 < order.length ? order[i + 1] : '60m';
  }

  Future<void> save() async {
    try {
      await _f.writeAsString(
        jsonEncode({
          'on': on,
          'autoOpen': autoOpen,
          'boost': boost,
          'tf': tf,
          'cap': cap,
          'lev': lev,
          'adapt': adapt,
          'recPool': recPool,
          'lossStreak': lossStreak,
          'wins': wins,
          'losses': losses,
          'pos': pos.map((e) => e.j()).toList(),
          'hist': hist.take(150).map((e) => e.j()).toList(),
          'notes': notes.take(100).toList(),
        }),
        flush: true,
      );
    } catch (_) {}
  }

  Future<void> load() async {
    try {
      if (!await _f.exists()) return;
      final d = jsonDecode(await _f.readAsString());
      if (d is! Map || !mounted) return;
      setState(() {
        on = d['on'] != false;
        autoOpen = d['autoOpen'] != false;
        boost = d['boost'] != false;
        tf = '${d['tf'] ?? '15m'}';
        cap = (d['cap'] as num?)?.toDouble() ?? 50;
        lev = (d['lev'] as num?)?.toDouble() ?? 50;
        adapt = (d['adapt'] as num?)?.toDouble() ?? 0.85;
        recPool = (d['recPool'] as num?)?.toDouble() ?? 0;
        lossStreak = (d['lossStreak'] as num?)?.toInt() ?? 0;
        wins = (d['wins'] as num?)?.toInt() ?? 0;
        losses = (d['losses'] as num?)?.toInt() ?? 0;
        if (d['pos'] is List) {
          pos
            ..clear()
            ..addAll((d['pos'] as List).whereType().map((e) => Pos.f(e)));
        }
        if (d['hist'] is List) {
          hist
            ..clear()
            ..addAll((d['hist'] as List).whereType().map((e) => Hist.f(e)));
        }
        if (d['notes'] is List && (d['notes'] as List).isNotEmpty) {
          notes
            ..clear()
            ..addAll((d['notes'] as List).map((e) => '$e'));
        }
        for (final c in coins) {
          calc(c);
        }
      });
    } catch (_) {}
  }

  void resetSafe() {
    setState(() {
      cap = 50;
      recPool = 0;
      lossStreak = 0;
      wins = 0;
      losses = 0;
      adapt = 0.85;
      pos.clear();
      hist.clear();
      notes
        ..clear()
        ..add('🔄 تصفير آمن: جلسة جديدة برأس مال 50\$ | ستوب -50% | هدف 200%+.');
    });
    save();
  }

  void calc(Coin c) {
    if (c.prevPrice <= 0) c.prevPrice = c.price;
    final w = _tfWeight(tf);
    final hiW = _tfWeight(_nextTf(tf));
    final tickMove = c.prevPrice > 0 ? ((c.price - c.prevPrice) / c.prevPrice) * 100 : 0.0;
    final symLosses = hist.where((h) => h.sym == c.sym && !h.win).length;
    final symWins = hist.where((h) => h.sym == c.sym && h.win).length;

    c.emaDiff = double.parse((c.chg * 0.65 * w + tickMove * 18).toStringAsFixed(2));
    c.up = double.parse(
      (50 + c.chg * 3.1 * w * adapt + c.emaDiff * 0.45).clamp(12, 95).toStringAsFixed(1),
    );
    c.rsi = double.parse((50 + c.chg * 2.2 * w + c.emaDiff * 0.35).clamp(18, 82).toStringAsFixed(1));
    c.side = c.up >= 52 ? 'LONG' : (c.up <= 48 ? 'SHORT' : (c.chg >= 0 ? 'LONG' : 'SHORT'));

    c.sideRange = c.chg.abs() < 1.35 && tickMove.abs() < 0.08;

    final hiSide = (c.chg * hiW) >= 0 ? 'LONG' : 'SHORT';
    final tfBonus = hiSide == c.side ? 5.0 : -4.0;
    final spikePenalty = tickMove.abs() > 1.35 ? -8.0 : 0.0;
    final rangePenalty = c.sideRange ? -10.0 : 0.0;
    final learnAdj = (symWins * 1.5 - symLosses * 2.5 - (lossStreak >= 2 ? 3.0 : 0.0)).clamp(-12.0, 8.0);
    final liqBonus = min(14.0, c.vol / 1e8);

    c.ai = double.parse(
      (56 + (c.up - 50).abs() * 1.35 + liqBonus + tfBonus + spikePenalty + rangePenalty + learnAdj)
          .clamp(45, 97)
          .toStringAsFixed(1),
    );

    final rsiOk = c.side == 'LONG' ? (c.rsi >= 48 && c.rsi <= 76) : (c.rsi <= 52 && c.rsi >= 24);
    c.scalpOk = !c.sideRange &&
        c.vol >= 3.5e7 &&
        c.chg.abs() >= 1.35 &&
        tickMove.abs() <= 1.35 &&
        rsiOk &&
        c.ai >= (lossStreak >= 2 ? 78 : 73);
  }

  Future>> _fetchCoinGecko() async {
    final ids = coins.map((c) => c.cgId).where((e) => e.isNotEmpty).toSet().join(',');
    if (ids.isEmpty) return {};
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final uri = Uri.parse(
          'https://api.coingecko.com/api/v3/simple/price?ids=$ids&vs_currencies=usd&include_24hr_change=true&include_24hr_vol=true');
      final req = await hc.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return {};
      final data = jsonDecode(await res.transform(utf8.decoder).join());
      if (data is! Map) return {};
      final out = <String, List<double>>{};
      for (final c in coins) {
        final item = data[c.cgId];
        if (item is Map) {
          final p = (item['usd'] as num?)?.toDouble() ?? 0;
          final ch = (item['usd_24h_change'] as num?)?.toDouble() ?? c.chg;
          final v = (item['usd_24h_vol'] as num?)?.toDouble() ?? c.vol;
          if (p > 0) out[c.sym] = [p, ch, v];
        }
      }
      return out;
    } catch (_) {
      return {};
    } finally {
      hc.close(force: true);
    }
  }

  Future>> _fetchCoinCap() async {
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final uri = Uri.parse('https://api.coincap.io/v2/assets?limit=150');
      final req = await hc.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return {};
      final root = jsonDecode(await res.transform(utf8.decoder).join());
      final arr = root is Map ? root['data'] : null;
      if (arr is! List) return {};

      final byId = <String, List<double>>{};
      final extra = <Coin>[];
      for (final it in arr) {
        if (it is! Map) continue;
        final id = '${it['id'] ?? ''}';
        final sym = '${it['symbol'] ?? ''}'.toUpperCase();
        final p = double.tryParse('${it['priceUsd'] ?? ''}') ?? 0;
        final ch = double.tryParse('${it['changePercent24Hr'] ?? ''}') ?? 0;
        final v = double.tryParse('${it['volumeUsd24Hr'] ?? ''}') ?? 0;
        if (p <= 0 || sym.isEmpty) continue;
        byId[id] = [p, ch, v];
        final pair = '${sym}USDT';
        final exists = coins.any((c) => c.sym == pair || c.ccId == id);
        if (!exists && v >= 3.5e7 && coins.length + extra.length < 120) {
          extra.add(Coin(pair, '${it['name'] ?? sym}', p, ch, v, ccId: id, prevPrice: p));
        }
      }

      final out = <String, List<double>>{};
      for (final c in coins) {
        if (c.ccId.isNotEmpty && byId[c.ccId] != null) {
          out[c.sym] = byId[c.ccId]!;
        }
      }
      if (extra.isNotEmpty && mounted) {
        setState(() => coins.addAll(extra));
      }
      return out;
    } catch (_) {
      return {};
    } finally {
      hc.close(force: true);
    }
  }

  Future<void> syncMarket() async {
    if (syncing) return;
    syncing = true;
    try {
      final results = await Future.wait([_fetchCoinGecko(), _fetchCoinCap()]);
      final m1 = results[0];
      final m2 = results[1];
      if (!mounted) return;

      int updated = 0;
      String tag = 'SIM';
      if (m1.isNotEmpty && m2.isNotEmpty) {
        tag = 'LIVE-MULTI';
      } else if (m1.isNotEmpty) {
        tag = 'LIVE-CG';
      } else if (m2.isNotEmpty) {
        tag = 'LIVE-CC';
      }

      if (m1.isNotEmpty || m2.isNotEmpty) {
        setState(() {
          for (final c in coins) {
            final a = m1[c.sym];
            final b = m2[c.sym];
            double? p, ch, v;
            if (a != null && b != null) {
              p = (a[0] + b[0]) / 2.0;
              ch = (a[1] + b[1]) / 2.0;
              v = max(a[2], b[2]);
            } else if (a != null) {
              p = a[0];
              ch = a[1];
              v = a[2];
            } else if (b != null) {
              p = b[0];
              ch = b[1];
              v = b[2];
            }
            if (p != null && p > 0) {
              if ((c.price - p).abs() > 1e-12) updated++;
              c.prevPrice = c.price;
              c.price = p;
              c.chg = ch ?? c.chg;
              c.vol = v ?? c.vol;
              calc(c);
            }
          }
          online = updated > 0 || m1.isNotEmpty || m2.isNotEmpty;
          srcLabel = online ? tag : 'OFFLINE';
          if (online) lastSync = DateTime.now();
        });
      } else {
        setState(() {
          online = false;
          srcLabel = 'OFFLINE';
        });
      }
    } finally {
      syncing = false;
    }
  }

  double _nextStageMargin(Pos? existing, Coin c) {
    if (cap < 0.3) return 0;
    if (existing == null) {
      if (c.ai >= 84 && cap >= 1.5) return min(cap * 0.14, 3.5).clamp(0.5, cap);
      final base = lossStreak >= 2 ? max(0.5, min(1.0, recPool * 0.25)) : 0.35;
      return min(base, cap);
    }
    if (existing.legs == 1) return min(1.0, cap);
    final need = max(0.35, (recPool > 0 ? recPool * 0.2 : 0.6));
    return min(need, cap);
  }

  void openManualPos(Coin c, {double? customMargin}) {
    if (c.price <= 0) return;
    final m = (customMargin ?? _nextStageMargin(null, c)).clamp(0.25, cap);
    if (cap < m || m < 0.25) return;
    final initTarget = (lossStreak >= 2 || recPool > 0) ? 250.0 : 200.0;
    setState(() {
      cap = max(0, cap - m);
      pos.insert(
        0,
        Pos(
          '${DateTime.now().microsecondsSinceEpoch}_${rng.nextInt(999)}',
          c.sym,
          c.side,
          tf,
          c.price,
          lev,
          m,
          legs: 1,
          sl: -50,
          target: initTarget,
          lockFloor: -50,
        ),
      );
      notes.insert(
        0,
        '📥 دخول يدوي ${c.sym} ${c.side} @ \$${fp(c.price)} | هامش ${m.toStringAsFixed(2)}\$ | هدف +${initTarget.toInt()}%',
      );
    });
    save();
  }

  void openAutoPos(Coin c) {
    if (c.price <= 0 || cap < 0.35) return;
    final idx = pos.indexWhere((p) => p.sym == c.sym && p.side == c.side);
    final existing = idx >= 0 ? pos[idx] : null;
    if (existing != null && existing.legs >= 3) return;
    final addM = _nextStageMargin(existing, c);
    if (addM < 0.25) return;

    setState(() {
      cap = max(0, cap - addM);
      if (existing == null) {
        final initTarget = (lossStreak >= 2 || recPool > 0) ? 250.0 : 200.0;
        pos.insert(
          0,
          Pos(
            '${DateTime.now().microsecondsSinceEpoch}',
            c.sym,
            c.side,
            tf,
            c.price,
            lev,
            addM,
            legs: 1,
            sl: -50,
            target: initTarget,
            lockFloor: -50,
          ),
        );
        notes.insert(
          0,
          '⚡ موجة ${c.sym} ${c.side} @ \$${fp(c.price)} | هامش ${addM.toStringAsFixed(2)}\$ | هدف +${initTarget.toInt()}%',
        );
      } else {
        final totalM = existing.margin + addM;
        existing.entry = ((existing.entry * existing.margin) + (c.price * addM)) / totalM;
        existing.margin = totalM;
        existing.legs += 1;
        existing.sl = -50;
        existing.target = max(200.0, (existing.target * 0.9) + (recPool > 0 ? 50.0 : 0.0));
        notes.insert(
          0,
          '🔁 تعزيز موجة ${c.sym} ${c.side} (مرحلة ${existing.legs}) | متوسط \$${fp(existing.entry)}',
        );
      }
    });
    save();
  }

  void closePos(Pos p, String reason) {
    final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
    final exP = c.price;
    double r = p.roi(exP);
    if (reason.contains('-50%')) r = min(r, p.sl);
    final returned = max(0.0, p.margin * (1 + r / 100));
    final pnl = returned - p.margin;
    final isWin = pnl >= 0;

    setState(() {
      pos.removeWhere((e) => e.id == p.id);
      cap += returned;
      if (isWin) {
        wins += 1;
        lossStreak = 0;
        recPool = max(0, recPool - pnl);
        adapt = (adapt + 0.03).clamp(0.45, 1.45);
        notes.insert(
          0,
          '✅ جني ربح ${p.sym} ($reason) +${pnl.toStringAsFixed(2)}\$ (${r.toStringAsFixed(1)}%) | الرصيد: ${cap.toStringAsFixed(2)}\$',
        );
      } else {
        losses += 1;
        lossStreak += 1;
        recPool += pnl.abs();
        adapt = (adapt - 0.04).clamp(0.45, 1.45);
        notes.insert(
          0,
          '❌ ستوب ${p.sym} ${pnl.toStringAsFixed(2)}\$ (سلسلة خسائر: $lossStreak) | للتعويض: ${recPool.toStringAsFixed(2)}\$',
        );
      }
      hist.insert(0, Hist(p.sym, p.side, p.entry, exP, r, pnl, reason, isWin));
    });
    save();
  }

  void cycle() {
    if (!on || !mounted) return;
    setState(() {
      for (final c in coins) {
        if (c.price <= 0) continue;
        if (!online) {
          c.prevPrice = c.price;
          final drift = ((c.up - 50) / 50) * 0.0022;
          final noise = (rng.nextDouble() - 0.49) * 0.0065;
          c.price = max(1e-8, c.price * (1 + drift + noise));
        }
        calc(c);
      }

      final toClose = <MapEntry<Pos, String>>[];
      for (final p in pos) {
        final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
        final r = p.roi(c.price);
        if (r > p.peak) p.peak = r;

        if (r <= p.sl) {
          toClose.add(MapEntry(p, 'ستوب (-50%)'));
          continue;
        }
        if (p.peak >= 75 && (p.peak - r) >= 28 && r > 15) {
          toClose.add(MapEntry(p, 'جني ربح عند التصحيح'));
          continue;
        }
        if (p.peak >= 120 && !p.locked) {
          p.locked = true;
          p.lockFloor = 10;
        }
        if (p.locked && p.peak >= 200) {
          p.lockFloor = max(p.lockFloor, p.peak - 45);
        }
        if (p.locked && r <= p.lockFloor) {
          toClose.add(MapEntry(p, 'تأمين ربح'));
          continue;
        }
        if (boost && r >= p.target * 0.92) {
          final mult = recPool > 0 ? 1.5 : 1.3;
          p.target = (p.target * mult).clamp(200, 1500);
          p.ext = true;
        }
        if (p.ext && p.peak >= 200 && p.peak - r >= 30) {
          toClose.add(MapEntry(p, 'هدف ممتد +200%'));
        }
      }
      for (final e in toClose) {
        closePos(e.key, e.value);
      }

      final now = DateTime.now();
      final maxAutoOpen = cap < 15 ? 4 : (lossStreak >= 2 ? 6 : 8);
      final minCapReserve = cap < 10 ? 0.5 : 2.0;
      if (autoOpen &&
          pos.length < maxAutoOpen &&
          cap > minCapReserve &&
          (lastAuto == null || now.difference(lastAuto!).inSeconds >= 4)) {
        final candidates = coins.where((c) => c.scalpOk && c.ai >= 73).toList()
          ..sort((a, b) => b.ai.compareTo(a.ai));
        if (candidates.isNotEmpty) {
          lastAuto = now;
          openAutoPos(candidates.first);
        }
      }
    });
    save();
  }

  void showEntrySheet(Coin c) {
    final t1 = 75.0;
    final t2 = 140.0;
    final t3 = (lossStreak >= 2 || recPool > 0) ? 250.0 : 200.0;
    final m = _nextStageMargin(null, c);
    final openSameCount = pos.where((p) => p.sym == c.sym && p.side == c.side).length;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141923),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${c.name} (${c.sym}) • ${c.side} • فريم $tf',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(
              'نسبة النجاح: ${c.ai}% | ${c.dirLabel} | RSI: ${c.rsi} | متاح: ${cap.toStringAsFixed(2)}\$ | مفتوح منها: $openSameCount',
              style: const TextStyle(fontSize: 11.5),
            ),
            const SizedBox(height: 8),
            Text('سعر الدخول الحالي: \$${fp(c.price)}'),
            Text(
                'TP1 (+${t1.toInt()}%): \$${fp(c.price * (1 + (c.side == 'LONG' ? 1 : -1) * (t1 / 100) / max(1, lev)))}',
                style: const TextStyle(color: Colors.greenAccent)),
            Text(
                'TP2 (+${t2.toInt()}%): \$${fp(c.price * (1 + (c.side == 'LONG' ? 1 : -1) * (t2 / 100) / max(1, lev)))}',
                style: const TextStyle(color: Colors.greenAccent)),
            Text(
                'TP3 / هدف ممتد (+${t3.toInt()}%+): \$${fp(c.price * (1 + (c.side == 'LONG' ? 1 : -1) * (t3 / 100) / max(1, lev)))}',
                style: const TextStyle(color: Colors.tealAccent)),
            Text(
                'Stop Loss (-50%): \$${fp(c.price * (1 + (c.side == 'LONG' ? -1 : 1) * 0.5 / max(1, lev)))}',
                style: const TextStyle(color: Colors.redAccent)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green[700]),
                  onPressed: () {
                    Navigator.pop(ctx);
                    openManualPos(c, customMargin: m);
                  },
                  child: Text('دخول (${m.toStringAsFixed(2)}\$) ⚡',
                      style: const TextStyle(color: Colors.white, fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.teal[700]),
                  onPressed: () {
                    Navigator.pop(ctx);
                    openManualPos(c, customMargin: min(cap, max(0.5, m * 2)));
                  },
                  child: const Text('تعزيز/تكرار +',
                      style: TextStyle(color: Colors.white, fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء'),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    for (final c in coins) {
      calc(c);
    }
    load().then((_) {
      syncMarket();
      cycle();
    });
    t1 = Timer.periodic(const Duration(seconds: 7), (_) {
      if (on) syncMarket();
    });
    t2 = Timer.periodic(const Duration(seconds: 2), (_) => cycle());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    save();
    if (s == AppLifecycleState.resumed) {
      load().then((_) {
        syncMarket();
        cycle();
      });
    }
  }

  @override
  void dispose() {
    save();
    WidgetsBinding.instance.removeObserver(this);
    t1?.cancel();
    t2?.cancel();
    super.dispose();
  }

  Widget _coinTile(Coin c, {bool showBadge = true}) {
    final isLong = c.side == 'LONG';
    return ListTile(
      dense: true,
      onTap: () => showEntrySheet(c),
      leading: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: isLong ? Colors.green[700] : Colors.red[700],
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        onPressed: () => showEntrySheet(c),
        child: Text('${c.side} $tf', style: const TextStyle(fontSize: 10, color: Colors.white)),
      ),
      title: Row(children: [
        Expanded(
          child: Text('${c.name} (${c.sym})',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis),
        ),
        if (showBadge)
          Text(c.dirLabel,
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  color: isLong ? Colors.greenAccent : Colors.redAccent)),
      ]),
      subtitle: Text(
        '\$${fp(c.price)} | 24h: ${c.chg.toStringAsFixed(1)}% | Vol: ${(c.vol / 1e6).toStringAsFixed(0)}M | نجاح: ${c.ai}% | RSI: ${c.rsi}${c.sideRange ? " | عرضي" : ""}',
        style: const TextStyle(fontSize: 10.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = coins
        .where((c) =>
            q.isEmpty ||
            c.sym.toLowerCase().contains(q.toLowerCase()) ||
            c.name.toLowerCase().contains(q.toLowerCase()))
        .toList();

    // عرض تنازلي حسب نسبة النجاح دائماً في السكالبينج وافتراضياً في السوق
    final scalpList = filtered.where((c) => c.scalpOk).toList()
      ..sort((a, b) => b.ai.compareTo(a.ai));

    final allList = [...filtered]..sort((a, b) => sortBy == 'vol'
        ? b.vol.compareTo(a.vol)
        : (sortBy == 'chg' ? b.chg.abs().compareTo(a.chg.abs()) : b.ai.compareTo(a.ai)));

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            'Ayman Crypto Pro | ${cap.toStringAsFixed(2)}\$ | $srcLabel',
            style: const TextStyle(fontSize: 12),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh, size: 20),
              onPressed: syncMarket,
            ),
            IconButton(
              icon: Icon(Icons.smart_toy, color: autoOpen ? Colors.greenAccent : Colors.white38),
              onPressed: () {
                setState(() => autoOpen = !autoOpen);
                save();
              },
            ),
            Switch(
              value: on,
              activeColor: Colors.greenAccent,
              onChanged: (v) {
                setState(() => on = v);
                save();
              },
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'سكالبينج (${scalpList.length})'),
              Tab(text: 'السوق (${allList.length})'),
              Tab(text: 'صفقاتي (${pos.length})'),
              const Tab(text: 'التعلم والإعداد'),
            ],
          ),
        ),
        body: TabBarView(children: [
          Column(children: [
            Padding(
              padding: const EdgeInsets.all(6),
              child: TextField(
                decoration: const InputDecoration(
                    hintText: 'بحث عملة...', isDense: true, border: OutlineInputBorder()),
                onChanged: (v) => setState(() => q = v),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: ['1m', '5m', '15m', '30m', '60m']
                    .map((x) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: ChoiceChip(
                            label: Text(x),
                            selected: tf == x,
                            onSelected: (_) {
                              setState(() {
                                tf = x;
                                for (final c in coins) {
                                  calc(c);
                                }
                              });
                              save();
                            },
                          ),
                        ))
                    .toList(),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: scalpList.length,
                itemBuilder: (_, i) => _coinTile(scalpList[i]),
              ),
            ),
          ]),
          Column(children: [
            Padding(
              padding: const EdgeInsets.all(6),
              child: TextField(
                decoration: const InputDecoration(
                    hintText: 'بحث في جميع العملات...', isDense: true, border: OutlineInputBorder()),
                onChanged: (v) => setState(() => q = v),
              ),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              ChoiceChip(
                  label: const Text('نسبة النجاح ↓'),
                  selected: sortBy == 'ai',
                  onSelected: (_) => setState(() => sortBy = 'ai')),
              ChoiceChip(
                  label: const Text('السيولة'),
                  selected: sortBy == 'vol',
                  onSelected: (_) => setState(() => sortBy = 'vol')),
              ChoiceChip(
                  label: const Text('الحركة'),
                  selected: sortBy == 'chg',
                  onSelected: (_) => setState(() => sortBy = 'chg')),
            ]),
            Expanded(
              child: ListView.builder(
                itemCount: allList.length,
                itemBuilder: (_, i) => _coinTile(allList[i]),
              ),
            ),
          ]),
          ListView(children: [
            ...pos.map((p) {
              final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
              final r = p.roi(c.price);
              final pnl = p.pnl(c.price);
              final tp1 = p.priceAtRoi(p.target * 0.4);
              final tp2 = p.priceAtRoi(p.target * 0.75);
              final tp3 = p.priceAtRoi(p.target);
              final slP = p.priceAtRoi(p.sl);
              return Card(
                margin: const EdgeInsets.all(6),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(
                        child: Text(
                          '${p.sym} • ${p.side} (${p.legs} مرحلة) | هامش ${p.margin.toStringAsFixed(2)}\$',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                      Text(
                        '${r >= 0 ? "+" : ""}${r.toStringAsFixed(1)}% (${pnl >= 0 ? "+" : ""}${pnl.toStringAsFixed(2)}\$)',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: r >= 0 ? Colors.greenAccent : Colors.redAccent),
                      ),
                    ]),
                    Text('دخول: \$${fp(p.entry)} | حالي: \$${fp(c.price)} | ستوب (-50%): \$${fp(slP)}',
                        style: const TextStyle(fontSize: 10.5)),
                    const SizedBox(height: 4),
                    Row(children: [
                      Expanded(
                          child: Text('TP1: \$${fp(tp1)}',
                              style: TextStyle(
                                  fontSize: 10,
                                  color: r >= p.target * 0.4 ? Colors.greenAccent : Colors.white70))),
                      Expanded(
                          child: Text('TP2: \$${fp(tp2)}',
                              style: TextStyle(
                                  fontSize: 10,
                                  color: r >= p.target * 0.75 ? Colors.greenAccent : Colors.white70))),
                      Expanded(
                          child: Text('TP3 (+${p.target.toInt()}%): \$${fp(tp3)}',
                              style: TextStyle(
                                  fontSize: 10,
                                  color: p.ext ? Colors.tealAccent : Colors.white70))),
                    ]),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        icon: const Icon(Icons.close, size: 15, color: Colors.redAccent),
                        label: const Text('إغلاق الصفقة فوراً',
                            style: TextStyle(fontSize: 11, color: Colors.redAccent)),
                        onPressed: () => closePos(p, 'يدوي'),
                      ),
                    ),
                  ]),
                ),
              );
            }),
            ...hist.map((h) => ListTile(
                  dense: true,
                  title: Text(
                      '${h.sym} ${h.side} (${h.reason}) • ${h.pnl >= 0 ? "+" : ""}${h.pnl.toStringAsFixed(2)}\$'),
                  subtitle: Text(
                      'دخول \$${fp(h.entry)} -> خروج \$${fp(h.exit)} (${h.roi.toStringAsFixed(1)}%)'),
                )),
          ]),
          ListView(padding: const EdgeInsets.all(10), children: [
            Text(
                'المصدر: $srcLabel${lastSync != null ? " (${lastSync!.hour.toString().padLeft(2, '0')}:${lastSync!.minute.toString().padLeft(2, '0')}:${lastSync!.second.toString().padLeft(2, '0')})" : ""}',
                style: const TextStyle(fontSize: 11, color: Colors.tealAccent)),
            const SizedBox(height: 4),
            Text('$healthState | رابح: $wins | خاسر: $losses | سلسلة خسائر: $lossStreak',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            const SizedBox(height: 6),
            SwitchListTile(
                title: const Text('فتح تلقائي للصفقات الخاطفة (تجنب العرضي)'),
                value: autoOpen,
                onChanged: (v) {
                  setState(() => autoOpen = v);
                  save();
                }),
            SwitchListTile(
                title: const Text('تمديد ومضاعفة الهدف (+200%+) للتعويض'),
                value: boost,
                onChanged: (v) {
                  setState(() => boost = v);
                  save();
                }),
            Text('الرافعة: ${lev.toInt()}x | التكيف: ${adapt.toStringAsFixed(2)}x ($adaptState)'),
            Slider(
                value: lev,
                min: 5,
                max: 100,
                onChanged: (v) {
                  setState(() => lev = v);
                  save();
                }),
            OutlinedButton.icon(
              icon: const Icon(Icons.restart_alt, color: Colors.orangeAccent),
              label: const Text('تصفير آمن إلى 50\$', style: TextStyle(color: Colors.orangeAccent)),
              onPressed: resetSafe,
            ),
            const Divider(),
            ...notes.map((n) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2.5),
                child: Text(n, style: const TextStyle(fontSize: 11)))),
          ]),
        ]),
      ),
    );
  }
}
