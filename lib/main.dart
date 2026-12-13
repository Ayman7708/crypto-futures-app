import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';

typedef PriceMap = Map<String, List<double>>;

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
  double price, prevPrice, chg, vol, rsi, emaDiff, ai, up, fundingRate;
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
      this.fundingRate = 0.0001,
      this.side = 'LONG',
      this.scalpOk = false,
      this.sideRange = false});
  double get downProb => (100.0 - up).clamp(5.0, 95.0);
  String get dirLabel =>
      side == 'LONG' ? 'صعود ${up.toStringAsFixed(1)}%' : 'هبوط ${downProb.toStringAsFixed(1)}%';
}

class Pos {
  final String id, sym, side, tf;
  double entry, margin, sl, target, peak, lockFloor, feePaid, fundingPaid;
  final double lev;
  int legs, fundingTicks;
  bool ext, locked;
  Pos(this.id, this.sym, this.side, this.tf, this.entry, this.lev, this.margin,
      {this.legs = 1,
      this.sl = -50,
      this.target = 200,
      this.peak = 0,
      this.lockFloor = 0,
      this.feePaid = 0,
      this.fundingPaid = 0,
      this.fundingTicks = 0,
      this.ext = false,
      this.locked = false});

  double get notional => margin * lev;

  double grossRoi(double cur) {
    if (entry <= 0 || cur <= 0) return 0;
    final rawMove = side == 'LONG' ? (cur - entry) / entry : (entry - cur) / entry;
    return (rawMove * lev * 100).clamp(-100.0, 2000.0);
  }

  double grossPnl(double cur) => (grossRoi(cur) / 100.0) * margin;

  double netPnl(double cur, {double estCloseFee = 0}) =>
      grossPnl(cur) - feePaid - fundingPaid - estCloseFee;

  double netRoi(double cur, {double estCloseFee = 0}) =>
      margin <= 0 ? 0 : (netPnl(cur, estCloseFee: estCloseFee) / margin) * 100.0;

  double priceAtRoi(double r) {
    final move = (r / 100.0) / max(1.0, lev);
    return max(1e-8, side == 'LONG' ? entry * (1 + move) : entry * (1 - move));
  }

  Map<String, dynamic> j() => {
        'id': id,
        'sym': sym,
        'side': side,
        'tf': tf,
        'entry': entry,
        'margin': margin,
        'lev': lev,
        'legs': legs,
        'sl': sl,
        'target': target,
        'peak': peak,
        'lockFloor': lockFloor,
        'feePaid': feePaid,
        'fundingPaid': fundingPaid,
        'fundingTicks': fundingTicks,
        'ext': ext,
        'locked': locked,
      };
  factory Pos.f(Map m) => Pos(
        '${m['id']}',
        '${m['sym']}',
        '${m['side']}',
        '${m['tf']}',
        (m['entry'] as num).toDouble(),
        (m['lev'] as num?)?.toDouble() ?? 20,
        (m['margin'] as num).toDouble(),
        legs: (m['legs'] as num?)?.toInt() ?? 1,
        sl: (m['sl'] as num?)?.toDouble() ?? -50,
        target: (m['target'] as num?)?.toDouble() ?? 200,
        peak: (m['peak'] as num?)?.toDouble() ?? 0,
        lockFloor: max(0.0, (m['lockFloor'] as num?)?.toDouble() ?? 0),
        feePaid: max(0.0, (m['feePaid'] as num?)?.toDouble() ?? 0),
        fundingPaid: (m['fundingPaid'] as num?)?.toDouble() ?? 0,
        fundingTicks: (m['fundingTicks'] as num?)?.toInt() ?? 0,
        ext: m['ext'] == true,
        locked: m['locked'] == true,
      );
}

class Hist {
  final String sym, side, reason;
  final double entry, exit, roi, pnl, fees, funding;
  final bool win;
  Hist(this.sym, this.side, this.entry, this.exit, this.roi, this.pnl, this.fees, this.funding,
      this.reason, this.win);
  Map<String, dynamic> j() => {
        'sym': sym,
        'side': side,
        'entry': entry,
        'exit': exit,
        'roi': roi,
        'pnl': pnl,
        'fees': fees,
        'funding': funding,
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
        (m['fees'] as num?)?.toDouble() ?? 0,
        (m['funding'] as num?)?.toDouble() ?? 0,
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
  String tf = '15m', q = '', sortBy = 'ai', srcLabel = 'CONNECTING';
  double cap = 50, lev = 20, adapt = 0.85, recPool = 0;
  static const double takerFeeRate = 0.0005;
  static const double slippageRate = 0.0002;
  int lossStreak = 0, wins = 0, losses = 0, cycleCount = 0;
  double totalFeesPaid = 0, totalFundingPaid = 0;
  DateTime? lastAuto, lastSync, lastSrcSwitch;

  final coins = <Coin>[
    Coin('BTCUSDT', 'Bitcoin', 88500, 2.5, 1e9, cgId: 'bitcoin', ccId: 'bitcoin', fundingRate: 0.0001),
    Coin('ETHUSDT', 'Ethereum', 3120, 1.7, 7e8, cgId: 'ethereum', ccId: 'ethereum', fundingRate: 0.0001),
    Coin('SOLUSDT', 'Solana', 145, -2.2, 5e8, cgId: 'solana', ccId: 'solana', fundingRate: 0.00015),
    Coin('BNBUSDT', 'BNB', 612, 1.8, 4e8, cgId: 'binancecoin', ccId: 'bnb', fundingRate: 0.0001),
    Coin('XRPUSDT', 'XRP', 1.42, -1.9, 4e8, cgId: 'ripple', ccId: 'xrp', fundingRate: 0.00012),
    Coin('PEPEUSDT', 'Pepe', 0.000014, 5.6, 4e8, cgId: 'pepe', ccId: 'pepe', fundingRate: 0.0002),
    Coin('DOGEUSDT', 'Dogecoin', 0.245, 3.1, 3e8, cgId: 'dogecoin', ccId: 'dogecoin', fundingRate: 0.00015),
    Coin('SUIUSDT', 'Sui', 3.45, 4.2, 3e8, cgId: 'sui', ccId: 'sui', fundingRate: 0.00018),
    Coin('UNIUSDT', 'Uniswap', 9.8, 2.2, 2e8, cgId: 'uniswap', ccId: 'uniswap', fundingRate: 0.0001),
    Coin('LDOUSDT', 'Lido DAO', 1.54, -1.8, 1.5e8, cgId: 'lido-dao', ccId: 'lido-dao', fundingRate: 0.0001),
    Coin('GRTUSDT', 'The Graph', 0.215, 2.4, 1.4e8, cgId: 'the-graph', ccId: 'the-graph', fundingRate: 0.0001),
    Coin('KAIAUSDT', 'Kaia', 0.168, 3.3, 1.5e8, cgId: 'kaia', ccId: 'kaia', fundingRate: 0.00015),
    Coin('SOSOUSDT', 'SoSoValue', 0.68, 4.7, 1.2e8, cgId: 'sosovalue', ccId: 'sosovalue', fundingRate: 0.00015),
    Coin('ZROUSDT', 'LayerZero', 3.92, 2.8, 1.8e8, cgId: 'layerzero', ccId: 'layerzero', fundingRate: 0.00012),
    Coin('AEROUSDT', 'Aerodrome', 1.18, 3.5, 1.3e8, cgId: 'aerodrome-finance', ccId: 'aerodrome-finance', fundingRate: 0.00015),
    Coin('SENTUSDT', 'Sentient', 0.02628, 2.6, 1.1e8, cgId: 'sentient', ccId: 'sentient', fundingRate: 0.00015),
    Coin('JASMYUSDT', 'JasmyCoin', 0.0245, -2.1, 1.6e8, cgId: 'jasmycoin', ccId: 'jasmy', fundingRate: 0.00015),
    Coin('NEARUSDT', 'Near', 5.15, 2.7, 2e8, cgId: 'near', ccId: 'near-protocol', fundingRate: 0.0001),
    Coin('APTUSDT', 'Aptos', 9.85, 2.0, 1.9e8, cgId: 'aptos', ccId: 'aptos', fundingRate: 0.0001),
    Coin('LINKUSDT', 'Chainlink', 18.9, 2.1, 2.2e8, cgId: 'chainlink', ccId: 'chainlink', fundingRate: 0.0001),
  ];
  final pos = <Pos>[];
  final hist = <Hist>[];
  final notes = <String>[
    'بدء البوت برأس مال 50\$ | مزامنة مباشرة كل ثانية مع حساب رسوم التداول والتمويل.'
  ];

  File get _f => File('${Directory.systemTemp.path}/ayman_crypto_state_fixed.json');

  List<File> get _legacyFiles => [
        File('${Directory.systemTemp.path}/acp_pro_v8.json'),
        File('${Directory.systemTemp.path}/acp_pro_v7.json'),
        File('${Directory.systemTemp.path}/acp_pro_v6.json'),
      ];

  String get adaptState => adapt < 0.7 ? 'متحفظ' : (adapt > 1.05 ? 'نشط' : 'متوازن');
  String get healthState => recPool > 0.01
      ? 'وضع تعويض خسائر (${recPool.toStringAsFixed(2)}\$)'
      : 'وضع تثبيت وتنمية الأرباح';

  bool get hasFreshFeed =>
      online && lastSync != null && DateTime.now().difference(lastSync!).inSeconds <= 5;

  double _tfWeight(String frame) =>
      const {'1m': 1.22, '5m': 1.12, '15m': 1.0, '30m': 0.92, '60m': 0.85}[frame] ?? 1.0;

  String _nextTf(String frame) {
    const order = ['1m', '5m', '15m', '30m', '60m'];
    final i = order.indexOf(frame);
    return i >= 0 && i + 1 < order.length ? order[i + 1] : '60m';
  }

  double _execPrice(double marketPrice, String side, {required bool isEntry}) {
    if (marketPrice <= 0) return marketPrice;
    final adverse = isEntry
        ? (side == 'LONG' ? (1 + slippageRate) : (1 - slippageRate))
        : (side == 'LONG' ? (1 - slippageRate) : (1 + slippageRate));
    return max(1e-8, marketPrice * adverse);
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
          'totalFeesPaid': totalFeesPaid,
          'totalFundingPaid': totalFundingPaid,
          'pos': pos.map((e) => e.j()).toList(),
          'hist': hist.take(250).map((e) => e.j()).toList(),
          'notes': notes.take(150).toList(),
        }),
        flush: true,
      );
    } catch (_) {}
  }

  Future<void> load() async {
    try {
      File? sourceFile;
      if (await _f.exists()) {
        sourceFile = _f;
      } else {
        for (final lf in _legacyFiles) {
          if (await lf.exists()) {
            sourceFile = lf;
            break;
          }
        }
      }
      if (sourceFile == null) return;
      final d = jsonDecode(await sourceFile.readAsString());
      if (d is! Map || !mounted) return;
      setState(() {
        on = d['on'] != false;
        autoOpen = d['autoOpen'] != false;
        boost = d['boost'] != false;
        tf = '${d['tf'] ?? '15m'}';
        cap = max(0.0, (d['cap'] as num?)?.toDouble() ?? 50);
        lev = ((d['lev'] as num?)?.toDouble() ?? 20).clamp(1, 100);
        adapt = (d['adapt'] as num?)?.toDouble() ?? 0.85;
        recPool = max(0.0, (d['recPool'] as num?)?.toDouble() ?? 0);
        lossStreak = (d['lossStreak'] as num?)?.toInt() ?? 0;
        wins = (d['wins'] as num?)?.toInt() ?? 0;
        losses = (d['losses'] as num?)?.toInt() ?? 0;
        totalFeesPaid = max(0.0, (d['totalFeesPaid'] as num?)?.toDouble() ?? 0);
        totalFundingPaid = (d['totalFundingPaid'] as num?)?.toDouble() ?? 0;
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
      if (sourceFile.path != _f.path) {
        await save();
      }
    } catch (_) {}
  }

  void resetSafe() {
    setState(() {
      cap = 50;
      recPool = 0;
      lossStreak = 0;
      wins = 0;
      losses = 0;
      totalFeesPaid = 0;
      totalFundingPaid = 0;
      adapt = 0.85;
      pos.clear();
      hist.clear();
      notes
        ..clear()
        ..add('🔄 تصفير آمن: جلسة جديدة برأس مال 50\$ مع مزامنة مباشرة كل ثانية.');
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
    c.fundingRate =
        double.parse((0.0001 + (c.chg.abs() * 0.00001)).clamp(0.00005, 0.0005).toStringAsFixed(6));

    c.sideRange = c.chg.abs() < 0.8 && tickMove.abs() < 0.04;

    final hiSide = (c.chg * hiW) >= 0 ? 'LONG' : 'SHORT';
    final tfBonus = hiSide == c.side ? 5.0 : -4.0;
    final spikePenalty = tickMove.abs() > 2.2 ? -6.0 : 0.0;
    final rangePenalty = c.sideRange ? -8.0 : 0.0;
    final learnAdj =
        (symWins * 1.5 - symLosses * 2.0 - (lossStreak >= 2 ? 2.0 : 0.0)).clamp(-10.0, 8.0);
    final liqBonus = min(14.0, c.vol / 1e8);

    c.ai = double.parse(
      (58 + (c.up - 50).abs() * 1.35 + liqBonus + tfBonus + spikePenalty + rangePenalty + learnAdj)
          .clamp(48, 97)
          .toStringAsFixed(1),
    );

    c.scalpOk = !c.sideRange && c.vol >= 2e7 && c.ai >= 64;
  }

  // مصدر مباشر وسريع لأسعار عقود فيوتشرز بينانس (24h ticker + markPrice/funding)
  Future<PriceMap> _fetchBinanceFutures() async {
    final wanted = coins.map((c) => c.sym).toSet();
    if (wanted.isEmpty) return {};
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final tUri = Uri.parse('https://fapi.binance.com/fapi/v1/ticker/24hr');
      final mUri = Uri.parse('https://fapi.binance.com/fapi/v1/premiumIndex');

      final tReq = await hc.getUrl(tUri);
      final tRes = await tReq.close().timeout(const Duration(seconds: 3));
      if (tRes.statusCode != 200) return {};
      final tJson = jsonDecode(await tRes.transform(utf8.decoder).join());
      if (tJson is! List) return {};

      final fundingBySym = <String, double>{};
      try {
        final mReq = await hc.getUrl(mUri);
        final mRes = await mReq.close().timeout(const Duration(seconds: 2));
        if (mRes.statusCode == 200) {
          final mJson = jsonDecode(await mRes.transform(utf8.decoder).join());
          if (mJson is List) {
            for (final it in mJson) {
              if (it is Map) {
                final s = '${it['symbol'] ?? ''}'.toUpperCase();
                final fr = double.tryParse('${it['lastFundingRate'] ?? ''}');
                if (wanted.contains(s) && fr != null) fundingBySym[s] = fr;
              }
            }
          }
        }
      } catch (_) {}

      final PriceMap out = {};
      for (final it in tJson) {
        if (it is! Map) continue;
        final s = '${it['symbol'] ?? ''}'.toUpperCase();
        if (!wanted.contains(s)) continue;
        final p = double.tryParse('${it['lastPrice'] ?? ''}') ?? 0;
        final ch = double.tryParse('${it['priceChangePercent'] ?? ''}') ?? 0;
        final v = double.tryParse('${it['quoteVolume'] ?? ''}') ?? 0;
        final fr = fundingBySym[s] ?? 0.0001;
        if (p > 0) out[s] = [p, ch, v, fr];
      }
      return out;
    } catch (_) {
      return {};
    } finally {
      hc.close(force: true);
    }
  }

  // مصدر احتياطي مباشر وسريع لأسعار عقود Bybit الخطية (USDT Perpetual)
  Future<PriceMap> _fetchBybitFutures() async {
    final wanted = coins.map((c) => c.sym).toSet();
    if (wanted.isEmpty) return {};
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final uri = Uri.parse('https://api.bybit.com/v5/market/tickers?category=linear');
      final req = await hc.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return {};
      final root = jsonDecode(await res.transform(utf8.decoder).join());
      final list = root is Map && root['result'] is Map ? root['result']['list'] : null;
      if (list is! List) return {};

      final PriceMap out = {};
      for (final it in list) {
        if (it is! Map) continue;
        final s = '${it['symbol'] ?? ''}'.toUpperCase();
        if (!wanted.contains(s)) continue;
        final p = double.tryParse('${it['lastPrice'] ?? ''}') ?? 0;
        final chPct = (double.tryParse('${it['price24hPcnt'] ?? ''}') ?? 0) * 100.0;
        final v = double.tryParse('${it['turnover24h'] ?? ''}') ?? 0;
        final fr = double.tryParse('${it['fundingRate'] ?? ''}') ?? 0.0001;
        if (p > 0) out[s] = [p, chPct, v, fr];
      }
      return out;
    } catch (_) {
      return {};
    } finally {
      hc.close(force: true);
    }
  }

  // مصدر إضافي سريع CryptoCompare
  Future<PriceMap> _fetchCryptoCompare() async {
    final syms = coins.map((c) => c.sym.replaceAll('USDT', '')).toSet().join(',');
    if (syms.isEmpty) return {};
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final uri =
          Uri.parse('https://min-api.cryptocompare.com/data/pricemultifull?fsyms=$syms&tsyms=USD');
      final req = await hc.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return {};
      final root = jsonDecode(await res.transform(utf8.decoder).join());
      final raw = root is Map ? root['RAW'] : null;
      if (raw is! Map) return {};
      final PriceMap out = {};
      for (final c in coins) {
        final base = c.sym.replaceAll('USDT', '');
        final usd = raw[base] is Map ? (raw[base] as Map)['USD'] : null;
        if (usd is Map) {
          final p = (usd['PRICE'] as num?)?.toDouble() ?? 0;
          final ch = (usd['CHANGEPCT24HOUR'] as num?)?.toDouble() ?? c.chg;
          final v = (usd['TOTALVOLUME24HTO'] as num?)?.toDouble() ?? c.vol;
          if (p > 0) out[c.sym] = [p, ch, v, c.fundingRate];
        }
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
      final results =
          await Future.wait([_fetchBinanceFutures(), _fetchBybitFutures(), _fetchCryptoCompare()]);
      final maps = results.where((m) => m.isNotEmpty).toList();
      if (!mounted) return;

      if (maps.isNotEmpty) {
        final tag = maps.length > 1
            ? 'LIVE-1S-MULTI'
            : (results[0].isNotEmpty ? 'LIVE-1S-BIN' : (results[1].isNotEmpty ? 'LIVE-1S-BYB' : 'LIVE-1S-CR'));
        final switched = srcLabel != tag;
        setState(() {
          for (final c in coins) {
            final valsP = <double>[];
            final valsC = <double>[];
            final valsF = <double>[];
            double maxV = c.vol;
            for (final m in maps) {
              final d = m[c.sym];
              if (d != null && d[0] > 0) {
                valsP.add(d[0]);
                valsC.add(d[1]);
                maxV = max(maxV, d[2]);
                if (d.length > 3) valsF.add(d[3]);
              }
            }
            if (valsP.isNotEmpty) {
              final rawP = valsP.reduce((a, b) => a + b) / valsP.length;
              final ch = valsC.reduce((a, b) => a + b) / valsC.length;
              final jumpPct = c.price > 0 ? ((rawP - c.price).abs() / c.price) * 100 : 0.0;
              double safeP = rawP;
              if (c.price > 0 && jumpPct > 8.0) {
                safeP = c.price * (1 + (rawP > c.price ? 0.03 : -0.03));
              } else if (switched && jumpPct > 1.5 && pos.any((p) => p.sym == c.sym)) {
                safeP = c.price * 0.7 + rawP * 0.3;
              }
              c.prevPrice = c.price;
              c.price = safeP;
              c.chg = ch;
              c.vol = maxV;
              if (valsF.isNotEmpty) {
                c.fundingRate = valsF.reduce((a, b) => a + b) / valsF.length;
              }
              calc(c);
            }
          }
          online = true;
          srcLabel = tag;
          lastSync = DateTime.now();
          if (switched) lastSrcSwitch = DateTime.now();
        });
      } else {
        final switched = srcLabel != 'OFFLINE';
        setState(() {
          online = false;
          srcLabel = 'OFFLINE';
          if (switched) lastSrcSwitch = DateTime.now();
        });
      }
    } finally {
      syncing = false;
    }
  }

  double _nextStageMargin(Pos? existing, Coin c) {
    if (cap < 0.5) return 0;
    if (existing == null) {
      if (c.ai >= 84 && cap >= 2.0) return min(cap * 0.16, 4.0).clamp(1.0, cap);
      final base = (lossStreak >= 2 || recPool > 0) ? 1.5 : 1.0;
      return min(base, cap);
    }
    if (existing.legs == 1) return min(1.5, cap);
    return min(max(1.0, recPool * 0.25), cap);
  }

  void openManualPos(Coin c, {double? customMargin}) {
    if (c.price <= 0) return;
    final m = (customMargin ?? _nextStageMargin(null, c)).clamp(0.5, cap);
    final openFee = m * lev * takerFeeRate;
    if (cap < m + openFee || m < 0.5) return;
    final execEntry = _execPrice(c.price, c.side, isEntry: true);
    final initTarget = (lossStreak >= 2 || recPool > 0) ? 250.0 : 200.0;

    setState(() {
      cap = max(0.0, cap - m - openFee);
      totalFeesPaid += openFee;
      pos.insert(
        0,
        Pos(
          '${DateTime.now().microsecondsSinceEpoch}_${rng.nextInt(999)}',
          c.sym,
          c.side,
          tf,
          execEntry,
          lev,
          m,
          legs: 1,
          sl: -50,
          target: initTarget,
          feePaid: openFee,
          fundingPaid: 0,
          peak: 0,
          lockFloor: 0,
        ),
      );
      notes.insert(
        0,
        '📥 دخول ${c.sym} ${c.side} @ \$${fp(execEntry)} | هامش ${m.toStringAsFixed(2)}\$ | رسوم فتح ${openFee.toStringAsFixed(3)}\$',
      );
    });
    save();
  }

  void openAutoPos(Coin c) {
    if (!hasFreshFeed || c.price <= 0 || cap < 1.0) return;
    final idx = pos.indexWhere((p) => p.sym == c.sym && p.side == c.side);
    final existing = idx >= 0 ? pos[idx] : null;
    if (existing != null && existing.legs >= 3) return;
    final addM = _nextStageMargin(existing, c);
    final addFee = addM * lev * takerFeeRate;
    if (addM < 0.75 || cap < addM + addFee) return;
    final execPrice = _execPrice(c.price, c.side, isEntry: true);

    setState(() {
      cap = max(0.0, cap - addM - addFee);
      totalFeesPaid += addFee;
      if (existing == null) {
        final initTarget = (lossStreak >= 2 || recPool > 0) ? 250.0 : 200.0;
        pos.insert(
          0,
          Pos(
            '${DateTime.now().microsecondsSinceEpoch}',
            c.sym,
            c.side,
            tf,
            execPrice,
            lev,
            addM,
            legs: 1,
            sl: -50,
            target: initTarget,
            feePaid: addFee,
            fundingPaid: 0,
            peak: 0,
            lockFloor: 0,
          ),
        );
        notes.insert(
          0,
          '⚡ موجة ${c.sym} ${c.side} @ \$${fp(execPrice)} | هامش ${addM.toStringAsFixed(2)}\$ | رسوم ${addFee.toStringAsFixed(3)}\$',
        );
      } else {
        final totalM = existing.margin + addM;
        existing.entry = ((existing.entry * existing.margin) + (execPrice * addM)) / totalM;
        existing.margin = totalM;
        existing.legs += 1;
        existing.feePaid += addFee;
        existing.sl = -50;
        existing.target = max(200.0, (existing.target * 0.95) + (recPool > 0 ? 50.0 : 0.0));
        final curR = existing.grossRoi(c.price);
        existing.peak = max(0.0, curR);
        existing.locked = false;
        existing.lockFloor = 0.0;
        existing.ext = false;
        notes.insert(
          0,
          '🔁 تعزيز ${c.sym} ${c.side} (مرحلة ${existing.legs}) | متوسط \$${fp(existing.entry)} | رسوم ${addFee.toStringAsFixed(3)}\$',
        );
      }
    });
    save();
  }

  void closePos(Pos p, String reason) {
    final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
    final exP = _execPrice(c.price, p.side, isEntry: false);
    final closeFee = p.notional * takerFeeRate;
    final totalPosFees = p.feePaid + closeFee;
    double r = p.grossRoi(exP);
    if (reason.contains('-50%')) r = min(r, p.sl);
    if (reason.contains('تصفية')) r = -95.0;

    final isProfitExit = reason.contains('تأمين') || reason.contains('جني') || reason.contains('هدف');
    final grossDollar = (r / 100.0) * p.margin;
    final netDollar = grossDollar - closeFee - p.fundingPaid;
    final netRoiPct = p.margin > 0 ? (netDollar / p.margin) * 100.0 : 0.0;

    if (isProfitExit && netDollar <= 0) return;

    final returned = max(0.0, p.margin + netDollar);
    final isWin = netDollar >= 0;

    setState(() {
      pos.removeWhere((e) => e.id == p.id);
      cap = max(0.0, cap + returned);
      totalFeesPaid += closeFee;
      if (isWin) {
        wins += 1;
        lossStreak = 0;
        recPool = max(0.0, recPool - netDollar);
        adapt = (adapt + 0.03).clamp(0.45, 1.45);
        notes.insert(
          0,
          '✅ إغلاق ${p.sym} ($reason) صافي +${netDollar.toStringAsFixed(2)}\$ (${netRoiPct.toStringAsFixed(1)}%) بعد رسوم ${totalPosFees.toStringAsFixed(3)}\$ | الرصيد: ${cap.toStringAsFixed(2)}\$',
        );
      } else {
        losses += 1;
        lossStreak += 1;
        recPool += netDollar.abs();
        adapt = (adapt - 0.04).clamp(0.45, 1.45);
        notes.insert(
          0,
          '❌ إغلاق ${p.sym} ($reason) صافي ${netDollar.toStringAsFixed(2)}\$ (${netRoiPct.toStringAsFixed(1)}%) شاملة الرسوم | الرصيد: ${cap.toStringAsFixed(2)}\$',
        );
      }
      hist.insert(
        0,
        Hist(
          p.sym,
          p.side,
          p.entry,
          exP,
          netRoiPct,
          netDollar,
          totalPosFees,
          p.fundingPaid,
          reason,
          isWin,
        ),
      );
    });
    save();
  }

  void cycle() {
    if (!on || !mounted) return;
    cycleCount += 1;
    final now = DateTime.now();
    final feedLive = hasFreshFeed;
    final inSwitchGrace = lastSrcSwitch != null && now.difference(lastSrcSwitch!).inSeconds < 6;
    final applyFunding = (cycleCount % 60 == 0);

    setState(() {
      for (final c in coins) {
        calc(c);
      }

      if (applyFunding && feedLive) {
        for (final p in pos) {
          final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
          final dirMult = p.side == 'LONG' ? 1.0 : -1.0;
          final fCost = p.notional * c.fundingRate * dirMult;
          p.fundingPaid += fCost;
          p.fundingTicks += 1;
          totalFundingPaid += fCost;
        }
      }

      // تقييم إغلاق الصفقات فقط عندما تكون الأسعار حية وغير مقطوعة
      if (feedLive && !inSwitchGrace) {
        final toClose = <MapEntry<Pos, String>>[];
        for (final p in pos) {
          final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
          final closeFee = p.notional * takerFeeRate;
          final r = p.grossRoi(c.price);
          final netR = p.netRoi(c.price, estCloseFee: closeFee);
          final netD = p.netPnl(c.price, estCloseFee: closeFee);

          if (r > p.peak && (r - p.peak) <= 200) {
            p.peak = r;
          } else if (p.peak <= 0 && r > 0) {
            p.peak = r;
          }

          if (r <= -90.0) {
            toClose.add(MapEntry(p, 'تصفية المركز'));
            continue;
          }

          if (r <= p.sl) {
            toClose.add(MapEntry(p, 'ستوب (-50%)'));
            continue;
          }

          if (p.peak >= 200) {
            p.locked = true;
            p.lockFloor = max(p.lockFloor, max(80.0, p.peak * 0.65));
          } else if (p.peak >= 120) {
            p.locked = true;
            p.lockFloor = max(p.lockFloor, max(40.0, p.peak * 0.55));
          }

          if (p.locked && netD > 0 && r <= p.lockFloor) {
            toClose.add(MapEntry(p, 'تأمين ربح (+${netR.toStringAsFixed(0)}%)'));
            continue;
          }
          if (p.peak >= 140 && (p.peak - r) >= 45 && r >= 75 && netD > 0) {
            toClose.add(MapEntry(p, 'جني ربح عند التصحيح'));
            continue;
          }
          if (boost && r >= p.target * 0.92) {
            final mult = recPool > 0 ? 1.5 : 1.3;
            p.target = (p.target * mult).clamp(200, 1500);
            p.ext = true;
          }
          if (p.ext && p.peak >= 200 && (p.peak - r) >= 35 && r >= 100 && netD > 0) {
            toClose.add(MapEntry(p, 'هدف ممتد +200%'));
          }
        }
        for (final e in toClose) {
          closePos(e.key, e.value);
        }
      }

      // فتح تلقائي فقط عند وجود تغذية سعرية حية ومحدّثة خلال آخر 5 ثوانٍ
      final maxAutoOpen = cap < 15 ? 3 : 5;
      final minCapReserve = cap < 10 ? 1.0 : 4.0;
      if (feedLive &&
          autoOpen &&
          pos.length < maxAutoOpen &&
          cap > minCapReserve &&
          (lastAuto == null || now.difference(lastAuto!).inSeconds >= 6)) {
        final candidates = coins.where((c) => c.scalpOk && c.ai >= 70).toList()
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
    final estFee = m * lev * takerFeeRate * 2;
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
            Text('${c.name} (${c.sym}) • ${c.side} • رافعة ${lev.toInt()}x • فريم $tf',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(
              'نجاح: ${c.ai}% | ${c.dirLabel} | تمويل: ${(c.fundingRate * 100).toStringAsFixed(3)}% | رسوم تقديرية: ${estFee.toStringAsFixed(3)}\$ | مفتوح: $openSameCount',
              style: const TextStyle(fontSize: 11),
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
                    openManualPos(c, customMargin: min(cap * 0.85, max(1.0, m * 2)));
                  },
                  child: const Text('تعزيز/تكرار +',
                      style: const TextStyle(color: Colors.white, fontSize: 12)),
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
    // مزامنة مباشرة كل ثانية واحدة مع السوق
    t1 = Timer.periodic(const Duration(seconds: 1), (_) {
      if (on) syncMarket();
    });
    // دورة تحليل ومتابعة الصفقات كل ثانية واحدة
    t2 = Timer.periodic(const Duration(seconds: 1), (_) => cycle());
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
            'Ayman Crypto Pro | ${cap.toStringAsFixed(2)}\$ | ${hasFreshFeed ? srcLabel : "NO-FEED"}',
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
              final closeFee = p.notional * takerFeeRate;
              final r = p.grossRoi(c.price);
              final netR = p.netRoi(c.price, estCloseFee: closeFee);
              final netD = p.netPnl(c.price, estCloseFee: closeFee);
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
                          '${p.sym} • ${p.side} ${p.lev.toInt()}x (${p.legs} مرحلة) | هامش ${p.margin.toStringAsFixed(2)}\$',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                      Text(
                        'صافي ${netR >= 0 ? "+" : ""}${netR.toStringAsFixed(1)}% (${netD >= 0 ? "+" : ""}${netD.toStringAsFixed(2)}\$)',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: netD >= 0 ? Colors.greenAccent : Colors.redAccent),
                      ),
                    ]),
                    Text(
                      'خام: ${r >= 0 ? "+" : ""}${r.toStringAsFixed(1)}% | رسوم: ${(p.feePaid + closeFee).toStringAsFixed(3)}\$ | تمويل: ${p.fundingPaid.toStringAsFixed(3)}\$',
                      style: const TextStyle(fontSize: 10, color: Colors.white70),
                    ),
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
                      '${h.sym} ${h.side} (${h.reason}) • صافي ${h.pnl >= 0 ? "+" : ""}${h.pnl.toStringAsFixed(2)}\$'),
                  subtitle: Text(
                      'دخول \$${fp(h.entry)} -> خروج \$${fp(h.exit)} (${h.roi.toStringAsFixed(1)}%) | رسوم ${h.fees.toStringAsFixed(3)}\$ | تمويل ${h.funding.toStringAsFixed(3)}\$'),
                )),
          ]),
          ListView(padding: const EdgeInsets.all(10), children: [
            Text(
                'المصدر: ${hasFreshFeed ? srcLabel : "NO-FEED"}${lastSync != null ? " | نبض: ${lastSync!.hour.toString().padLeft(2, '0')}:${lastSync!.minute.toString().padLeft(2, '0')}:${lastSync!.second.toString().padLeft(2, '0')}" : ""}',
                style: TextStyle(
                    fontSize: 11, color: hasFreshFeed ? Colors.tealAccent : Colors.redAccent)),
            const SizedBox(height: 4),
            Text('$healthState | رابح: $wins | خاسر: $losses | سلسلة خسائر: $lossStreak',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            const SizedBox(height: 2),
            Text(
                'إجمالي رسوم التداول: ${totalFeesPaid.toStringAsFixed(3)}\$ | صافي التمويل: ${totalFundingPaid.toStringAsFixed(3)}\$',
                style: const TextStyle(fontSize: 11, color: Colors.amberAccent)),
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
                max: 50,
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
