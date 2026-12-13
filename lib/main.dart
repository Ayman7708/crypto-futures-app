import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const AymanCryptoProApp());

class AymanCryptoProApp extends StatelessWidget {
  const AymanCryptoProApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ayman Crypto Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0E11),
        cardColor: const Color(0xFF171C24),
        primaryColor: const Color(0xFFFCD535),
      ),
      home: const Directionality(textDirection: TextDirection.rtl, child: ProTerminalScreen()),
    );
  }
}

enum Exchange { binance, bybit, okx }

extension ExchangeExt on Exchange {
  String get title => switch (this) {
        Exchange.binance => 'Binance',
        Exchange.bybit => 'Bybit',
        Exchange.okx => 'OKX',
      };
}

String formatPrice(double p) {
  if (p <= 0) return '0.00';
  if (p >= 1000) return p.toStringAsFixed(2);
  if (p >= 10) return p.toStringAsFixed(3);
  if (p >= 1) return p.toStringAsFixed(4);
  if (p >= 0.01) return p.toStringAsFixed(6);
  return p.toStringAsFixed(8);
}

class MarketCoin {
  final String symbol;
  final String name;
  final String okxInstId;
  double price;
  final Map<Exchange, double> exPrices;
  double change24h;
  double volume24h;
  double rsi;
  double aiSuccessPct;
  double upwardProb;
  String side;
  double score;

  MarketCoin({
    required this.symbol,
    required this.name,
    required this.okxInstId,
    required this.price,
    required this.change24h,
    required this.volume24h,
    required this.rsi,
    required this.aiSuccessPct,
    required this.upwardProb,
    required this.side,
    required this.score,
  }) : exPrices = {
          Exchange.binance: price,
          Exchange.bybit: price,
          Exchange.okx: price,
        };

  double priceOf(Exchange ex) => exPrices[ex] ?? price;

  void setPriceOf(Exchange ex, double val) {
    if (val <= 0) return;
    exPrices[ex] = val;
    price = val;
  }

  bool get isStableOrDead =>
      const {'USDTUSDT', 'USDCUSDT', 'FDUSDUSDT', 'DAIUSDT', 'USDEUSDT', 'PYUSDUSDT', 'USDGUSDT', 'USYCUSDT', 'UUSDT'}.contains(symbol) ||
      change24h.abs() < 0.15;
}

class ActivePosition {
  final String id;
  final Exchange exchange;
  final String symbol;
  final String name;
  final String side;
  final String tf;
  final double entryPrice;
  final double leverage;
  final double marginUsdt;
  final double slRoi;
  double targetRoi;
  double peakRoi;
  bool extended;
  final bool isAutoOpened;
  final DateTime openedAt;

  ActivePosition({
    required this.id,
    required this.exchange,
    required this.symbol,
    required this.name,
    required this.side,
    required this.tf,
    required this.entryPrice,
    required this.leverage,
    required this.marginUsdt,
    this.slRoi = -50.0,
    this.targetRoi = 200.0,
    this.peakRoi = 0.0,
    this.extended = false,
    this.isAutoOpened = false,
    required this.openedAt,
  });

  double roi(double cur) {
    if (entryPrice <= 0 || cur <= 0) return 0.0;
    final raw = side == 'LONG' ? (cur - entryPrice) / entryPrice : (entryPrice - cur) / entryPrice;
    return raw * leverage * 100.0;
  }

  double pnl(double cur) => (roi(cur) / 100.0) * marginUsdt;

  double progressToTarget(double cur) {
    final r = roi(cur);
    if (r <= 0 || targetRoi <= 0) return 0.0;
    return ((r / targetRoi) * 100.0).clamp(0.0, 150.0);
  }
}

class ClosedTradeLog {
  final String symbol;
  final String name;
  final Exchange exchange;
  final String side;
  final String tf;
  final double entryPrice;
  final double exitPrice;
  final double leverage;
  final double marginUsdt;
  final double roiPct;
  final double pnlUsdt;
  final String reason;
  final String lesson;
  final DateTime closedAt;

  ClosedTradeLog({
    required this.symbol,
    required this.name,
    required this.exchange,
    required this.side,
    required this.tf,
    required this.entryPrice,
    required this.exitPrice,
    required this.leverage,
    required this.marginUsdt,
    required this.roiPct,
    required this.pnlUsdt,
    required this.reason,
    required this.lesson,
    required this.closedAt,
  });

  bool get isWin => pnlUsdt > 0;

  Map<String, dynamic> toJson() => {
        'exchange': exchange.title,
        'symbol': symbol,
        'side': side,
        'tf': tf,
        'entry': entryPrice,
        'exit': exitPrice,
        'lev': leverage,
        'margin': marginUsdt,
        'roi_pct': double.parse(roiPct.toStringAsFixed(2)),
        'pnl_usdt': double.parse(pnlUsdt.toStringAsFixed(2)),
        'reason': reason,
        'lesson': lesson,
        'closed_at': closedAt.toIso8601String(),
      };
}

class ProTerminalScreen extends StatefulWidget {
  const ProTerminalScreen({super.key});

  @override
  State<ProTerminalScreen> createState() => _ProTerminalScreenState();
}

class _ProTerminalScreenState extends State<ProTerminalScreen> {
  WebSocket? _ws;
  StreamSubscription? _wsSub;
  Timer? _marketSyncTimer;
  Timer? _tickTimer;
  DateTime? _lastAutoOpenAt;

  Exchange selectedEx = Exchange.binance;
  final Map<Exchange, bool> isLiveAccount = {
    Exchange.binance: true,
    Exchange.bybit: true,
    Exchange.okx: true,
  };

  bool botRunning = true;
  bool autoTradeEnabled = true;
  bool selfLearningEnabled = true;
  bool trendProfitBoost = true;
  bool alertDismissed = false;

  String timeframe = '15m';
  final List<String> timeframes = ['1m', '5m', '15m', '30m', '60m'];
  String searchQuery = '';

  double capitalUsdt = 50.0;
  double marginPerTrade = 10.0;
  double leverage = 20.0;
  double adaptFactor = 0.85;
  double stopRecoveryPool = 0.0;
  int maxAutoPositions = 6;

  final List<String> learningNotes = [
    'تهيئة محرك التعلم الذكي برأس مال 50.00\$: حد الستوب -50%، الهدف الأساسي +200% يتضاعف مع استمرار الاتجاه لتعويض الستوب.',
  ];

  final List<MarketCoin> coins = [
    MarketCoin(symbol: 'BTCUSDT', name: 'Bitcoin (BTC)', okxInstId: 'BTC-USDT-SWAP', price: 88500.0, change24h: 2.60, volume24h: 1950000000, rsi: 61.2, aiSuccessPct: 84.0, upwardProb: 75.0, side: 'LONG', score: 93.0),
    MarketCoin(symbol: 'ETHUSDT', name: 'Ethereum (ETH)', okxInstId: 'ETH-USDT-SWAP', price: 3120.0, change24h: 1.65, volume24h: 980000000, rsi: 58.4, aiSuccessPct: 79.0, upwardProb: 69.0, side: 'LONG', score: 87.5),
    MarketCoin(symbol: 'SOLUSDT', name: 'Solana (SOL)', okxInstId: 'SOL-USDT-SWAP', price: 145.20, -2.40, volume24h: 690000000, rsi: 38.5, aiSuccessPct: 81.5, upwardProb: 31.0, side: 'SHORT', score: 90.0),
    MarketCoin(symbol: 'BNBUSDT', name: 'BNB (BNB)', okxInstId: 'BNB-USDT-SWAP', price: 612.0, 1.75, volume24h: 430000000, rsi: 57.9, aiSuccessPct: 77.5, upwardProb: 68.5, side: 'LONG', score: 85.0),
    MarketCoin(symbol: 'XRPUSDT', name: 'XRP (XRP)', okxInstId: 'XRP-USDT-SWAP', price: 1.42, -1.95, volume24h: 550000000, rsi: 40.1, aiSuccessPct: 76.5, upwardProb: 36.0, side: 'SHORT', score: 82.5),
    MarketCoin(symbol: 'PEPEUSDT', name: 'Pepe (PEPE)', okxInstId: 'PEPE-USDT-SWAP', price: 0.0000142, 5.80, volume24h: 510000000, rsi: 66.8, aiSuccessPct: 86.0, upwardProb: 80.0, side: 'LONG', score: 95.0),
    MarketCoin(symbol: 'DOGEUSDT', name: 'Dogecoin (DOGE)', okxInstId: 'DOGE-USDT-SWAP', price: 0.245, 3.20, volume24h: 470000000, rsi: 62.5, aiSuccessPct: 80.5, upwardProb: 73.0, side: 'LONG', score: 88.0),
    MarketCoin(symbol: 'SUIUSDT', name: 'Sui (SUI)', okxInstId: 'SUI-USDT-SWAP', price: 3.45, 4.35, volume24h: 360000000, rsi: 64.0, aiSuccessPct: 83.0, upwardProb: 76.5, side: 'LONG', score: 91.5),
    MarketCoin(symbol: 'UNIUSDT', name: 'Uniswap (UNI)', okxInstId: 'UNI-USDT-SWAP', price: 9.80, 2.15, volume24h: 210000000, rsi: 59.1, aiSuccessPct: 78.0, upwardProb: 68.0, side: 'LONG', score: 84.5),
    MarketCoin(symbol: 'LDOUSDT', name: 'Lido DAO (LDO)', okxInstId: 'LDO-USDT-SWAP', price: 1.54, -1.80, volume24h: 165000000, rsi: 41.2, aiSuccessPct: 75.5, upwardProb: 38.0, side: 'SHORT', score: 80.0),
    MarketCoin(symbol: 'GRTUSDT', name: 'The Graph (GRT)', okxInstId: 'GRT-USDT-SWAP', price: 0.215, 2.50, volume24h: 145000000, rsi: 58.7, aiSuccessPct: 77.0, upwardProb: 67.5, side: 'LONG', score: 82.0),
    MarketCoin(symbol: 'KAIAUSDT', name: 'Kaia (KAIA)', okxInstId: 'KAIA-USDT-SWAP', price: 0.168, 3.40, volume24h: 155000000, rsi: 61.8, aiSuccessPct: 79.5, upwardProb: 71.0, side: 'LONG', score: 85.5),
    MarketCoin(symbol: 'SOSOUSDT', name: 'SoSoValue (SOSO)', okxInstId: 'SOSO-USDT-SWAP', price: 0.68, 4.90, volume24h: 130000000, rsi: 63.4, aiSuccessPct: 81.0, upwardProb: 74.0, side: 'LONG', score: 87.0),
    MarketCoin(symbol: 'ZROUSDT', name: 'LayerZero (ZRO)', okxInstId: 'ZRO-USDT-SWAP', price: 3.92, 2.85, volume24h: 190000000, rsi: 59.8, aiSuccessPct: 78.5, upwardProb: 69.5, side: 'LONG', score: 84.0),
    MarketCoin(symbol: 'AEROUSDT', name: 'Aerodrome (AERO)', okxInstId: 'AERO-USDT-SWAP', price: 1.18, 3.65, volume24h: 140000000, rsi: 62.0, aiSuccessPct: 80.0, upwardProb: 72.0, side: 'LONG', score: 86.0),
    MarketCoin(symbol: 'SENTUSDT', name: 'Sentient (SENT)', okxInstId: 'SENT-USDT-SWAP', price: 0.048, 2.70, volume24h: 120000000, rsi: 57.5, aiSuccessPct: 76.0, upwardProb: 66.5, side: 'LONG', score: 81.0),
    MarketCoin(symbol: 'ZBCNUSDT', name: 'Zebec (ZBCN)', okxInstId: 'ZBCN-USDT-SWAP', price: 0.0024, 1.95, volume24h: 110000000, rsi: 56.2, aiSuccessPct: 75.0, upwardProb: 64.5, side: 'LONG', score: 79.5),
    MarketCoin(symbol: 'JASMYUSDT', name: 'JasmyCoin (JASMY)', okxInstId: 'JASMY-USDT-SWAP', price: 0.0245, -2.20, volume24h: 175000000, rsi: 39.4, aiSuccessPct: 77.0, upwardProb: 35.5, side: 'SHORT', score: 81.5),
    MarketCoin(symbol: 'NEARUSDT', name: 'Near (NEAR)', okxInstId: 'NEAR-USDT-SWAP', price: 5.15, 2.80, volume24h: 240000000, rsi: 60.4, aiSuccessPct: 78.5, upwardProb: 70.0, side: 'LONG', score: 85.0),
    MarketCoin(symbol: 'APTUSDT', name: 'Aptos (APT)', okxInstId: 'APT-USDT-SWAP', price: 9.85, 2.05, volume24h: 205000000, rsi: 57.8, aiSuccessPct: 76.5, upwardProb: 66.0, side: 'LONG', score: 82.0),
    MarketCoin(symbol: 'ARBUSDT', name: 'Arbitrum (ARB)', okxInstId: 'ARB-USDT-SWAP', price: 0.92, -1.55, volume24h: 185000000, rsi: 42.0, aiSuccessPct: 75.0, upwardProb: 39.0, side: 'SHORT', score: 79.0),
    MarketCoin(symbol: 'LINKUSDT', name: 'Chainlink (LINK)', okxInstId: 'LINK-USDT-SWAP', price: 18.90, 2.10, volume24h: 250000000, rsi: 58.9, aiSuccessPct: 77.5, upwardProb: 67.5, side: 'LONG', score: 83.5),
    MarketCoin(symbol: 'AVAXUSDT', name: 'Avalanche (AVAX)', okxInstId: 'AVAX-USDT-SWAP', price: 28.40, -1.70, volume24h: 225000000, rsi: 41.5, aiSuccessPct: 75.5, upwardProb: 38.5, side: 'SHORT', score: 80.5),
    MarketCoin(symbol: 'ADAUSDT', name: 'Cardano (ADA)', okxInstId: 'ADA-USDT-SWAP', price: 0.78, -1.35, volume24h: 215000000, rsi: 43.2, aiSuccessPct: 74.0, upwardProb: 41.0, side: 'SHORT', score: 78.0),
    MarketCoin(symbol: 'LTCUSDT', name: 'Litecoin (LTC)', okxInstId: 'LTC-USDT-SWAP', price: 96.40, 1.45, volume24h: 265000000, rsi: 56.7, aiSuccessPct: 76.0, upwardProb: 65.0, side: 'LONG', score: 82.5),
    MarketCoin(symbol: 'AAVEUSDT', name: 'Aave (AAVE)', okxInstId: 'AAVE-USDT-SWAP', price: 178.0, -1.85, volume24h: 180000000, rsi: 40.8, aiSuccessPct: 75.5, upwardProb: 37.5, side: 'SHORT', score: 80.0),
  ];

  final List<ActivePosition> positions = [];
  final List<ClosedTradeLog> closedTrades = [];

  @override
  void initState() {
    super.initState();
    for (final c in coins) {
      _computeCoinMetrics(c);
    }
    _syncLiveMarketsAndExpandCoins();
    _connectAllTickersWs();

    _marketSyncTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (mounted && botRunning) _syncLiveMarketsAndExpandCoins();
    });

    _tickTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !botRunning) return;
      setState(() {
        for (final c in coins) {
          _computeCoinMetrics(c);
        }
        _checkPositionsRules();
        _runAutoOpenEngine();
      });
    });
  }

  Future<void> _connectAllTickersWs() async {
    const url = 'wss://fstream.binance.com/ws/!ticker@arr';
    try {
      await _wsSub?.cancel();
      await _ws?.close();
      final socket = await WebSocket.connect(url);
      if (!mounted) {
        await socket.close();
        return;
      }
      _ws = socket;
      _wsSub = socket.listen(
        (raw) {
          final decoded = jsonDecode(raw.toString());
          if (decoded is! List || !mounted) return;
          final liveMap = <String, Map<String, double>>{};
          for (final item in decoded) {
            if (item is! Map) continue;
            final sym = item['s']?.toString() ?? '';
            if (!sym.endsWith('USDT')) continue;
            final p = double.tryParse(item['c']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['P']?.toString() ?? '') ?? 0.0;
            final vol = double.tryParse(item['q']?.toString() ?? '') ?? 0.0;
            if (p > 0) liveMap[sym] = {'p': p, 'c': chg, 'v': vol};
          }
          if (liveMap.isEmpty) return;

          setState(() {
            for (final c in coins) {
              final m = liveMap[c.symbol];
              if (m != null) {
                final lp = m['p']!;
                c.setPriceOf(Exchange.binance, lp);
                c.exPrices[Exchange.bybit] = lp * 1.0002;
                c.exPrices[Exchange.okx] = lp * 0.9998;
                c.change24h = m['c']!;
                if (m['v']! > 0) c.volume24h = m['v']!;
                _computeCoinMetrics(c);
              }
            }
            _checkPositionsRules();
            _runAutoOpenEngine();
          });
        },
        onError: (_) => Future.delayed(const Duration(seconds: 4), _connectAllTickersWs),
        onDone: () {
          if (mounted) Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
        },
      );
    } catch (_) {
      if (mounted) Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
    }
  }

  Future<void> _syncLiveMarketsAndExpandCoins() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final bybitPrices = <String, double>{};
      final okxPrices = <String, double>{};

      final bReq = await client.getUrl(Uri.parse('https://api.bybit.com/v5/market/tickers?category=linear'));
      final bRes = await bReq.close();
      if (bRes.statusCode == 200) {
        final bBody = await bRes.transform(utf8.decoder).join();
        final bJson = jsonDecode(bBody);
        final bResult = bJson is Map ? bJson['result'] : null;
        final bList = bResult is Map ? bResult['list'] : null;
        if (bList is List) {
          for (final item in bList) {
            if (item is! Map) continue;
            final sym = item['symbol']?.toString() ?? '';
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            if (sym.isNotEmpty && lp > 0) bybitPrices[sym] = lp;
          }
        }
      }

      final oReq = await client.getUrl(Uri.parse('https://www.okx.com/api/v5/market/tickers?instType=SWAP'));
      final oRes = await oReq.close();
      if (oRes.statusCode == 200) {
        final oBody = await oRes.transform(utf8.decoder).join();
        final oJson = jsonDecode(oBody);
        final oData = oJson is Map ? oJson['data'] : null;
        if (oData is List) {
          for (final item in oData) {
            if (item is! Map) continue;
            final inst = item['instId']?.toString() ?? '';
            final lp = double.tryParse(item['last']?.toString() ?? '') ?? 0.0;
            if (inst.isNotEmpty && lp > 0) okxPrices[inst] = lp;
          }
        }
      }

      final fReq = await client.getUrl(Uri.parse('https://fapi.binance.com/fapi/v1/ticker/24hr'));
      final fRes = await fReq.close();
      if (fRes.statusCode == 200) {
        final fBody = await fRes.transform(utf8.decoder).join();
        final fList = jsonDecode(fBody);
        if (fList is List && mounted) {
          final existingBySym = {for (final c in coins) c.symbol: c};
          final extraCandidates = <MarketCoin>[];

          for (final item in fList) {
            if (item is! Map) continue;
            final sym = item['symbol']?.toString() ?? '';
            if (!sym.endsWith('USDT')) continue;
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['priceChangePercent']?.toString() ?? '') ?? 0.0;
            final vol = double.tryParse(item['quoteVolume']?.toString() ?? '') ?? 0.0;
            if (lp <= 0) continue;

            final found = existingBySym[sym];
            if (found != null) {
              found.setPriceOf(Exchange.binance, lp);
              found.exPrices[Exchange.bybit] = bybitPrices[sym] ?? lp;
              final baseTick = sym.replaceAll('USDT', '');
              final okxKey = '$baseTick-USDT-SWAP';
              found.exPrices[Exchange.okx] = okxPrices[okxKey] ?? lp;
              found.change24h = chg;
              if (vol > 0) found.volume24h = vol;
              _computeCoinMetrics(found);
            } else if (vol >= 15000000 && coins.length + extraCandidates.length < 120) {
              final baseTick = sym.replaceAll('USDT', '');
              final okxKey = '$baseTick-USDT-SWAP';
              final newCoin = MarketCoin(
                symbol: sym,
                name: '$baseTick ($baseTick)',
                okxInstId: okxKey,
                price: lp,
                change24h: chg,
                volume24h: vol,
                rsi: 50.0,
                aiSuccessPct: 70.0,
                upwardProb: 50.0,
                side: chg >= 0 ? 'LONG' : 'SHORT',
                score: 60.0,
              );
              newCoin.setPriceOf(Exchange.binance, lp);
              newCoin.exPrices[Exchange.bybit] = bybitPrices[sym] ?? lp;
              newCoin.exPrices[Exchange.okx] = okxPrices[okxKey] ?? lp;
              _computeCoinMetrics(newCoin);
              if (!newCoin.isStableOrDead) extraCandidates.add(newCoin);
            }
          }

          setState(() {
            for (final c in coins) {
              if (bybitPrices.containsKey(c.symbol)) c.exPrices[Exchange.bybit] = bybitPrices[c.symbol]!;
              if (okxPrices.containsKey(c.okxInstId)) c.exPrices[Exchange.okx] = okxPrices[c.okxInstId]!;
            }
            if (extraCandidates.isNotEmpty) {
              coins.addAll(extraCandidates);
            }
          });
        }
      }
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  void _computeCoinMetrics(MarketCoin c) {
    if (c.isStableOrDead) {
      c.upwardProb = 50.0;
      c.rsi = 50.0;
      c.aiSuccessPct = 50.0;
      c.side = 'LONG';
      c.score = 10.0;
      return;
    }
    final tfWeight = {'1m': 1.18, '5m': 1.08, '15m': 1.00, '30m': 0.94, '60m': 0.88}[timeframe] ?? 1.0;
    final up = (52.0 + (c.change24h * 3.3 * tfWeight * adaptFactor)).clamp(15.0, 94.0);
    c.upwardProb = double.parse(up.toStringAsFixed(1));
    c.rsi = double.parse((50.0 + (c.change24h * 2.4 * tfWeight)).clamp(22.0, 79.0).toStringAsFixed(1));

    if (c.upwardProb >= 55.0) {
      c.side = 'LONG';
    } else if (c.upwardProb <= 45.0) {
      c.side = 'SHORT';
    } else {
      c.side = c.change24h >= 0 ? 'LONG' : 'SHORT';
    }

    final dirStrength = (c.upwardProb - 50.0).abs() * 1.4;
    final volBonus = min(16.0, c.volume24h / 90000000.0);
    final winBonus = (winRate - 50.0) * 0.25;
    c.aiSuccessPct = double.parse((58.0 + dirStrength + volBonus + winBonus).clamp(54.0, 96.5).toStringAsFixed(1));
    c.score = double.parse((c.aiSuccessPct + min(15.0, c.volume24h / 120000000.0)).clamp(20.0, 99.5).toStringAsFixed(1));
  }

  /// محرك الفتح التلقائي للصفقات عالية الدقة
  void _runAutoOpenEngine() {
    if (!botRunning || !autoTradeEnabled) return;
    if (positions.length >= maxAutoPositions) return;

    final now = DateTime.now();
    if (_lastAutoOpenAt != null && now.difference(_lastAutoOpenAt!).inSeconds < 8) {
      return;
    }

    final candidates = filteredCoins.where((c) {
      if (c.aiSuccessPct < 78.0) return false;
      final alreadyOpen = positions.any((p) => p.symbol == c.symbol && p.exchange == selectedEx);
      return !alreadyOpen;
    }).toList();

    if (candidates.isEmpty) return;

    final best = candidates.first;
    final useMargin = min(marginPerTrade, capitalUsdt);
    if (useMargin < 1.0) return;

    _lastAutoOpenAt = now;
    _openPosition(best, isAuto: true, silent: true);
  }

  void _checkPositionsRules() {
    final pendingClose = <MapEntry<ActivePosition, String>>[];
    for (final p in positions) {
      final coin = coins.firstWhere((c) => c.symbol == p.symbol, orElse: () => coins.first);
      final cur = coin.priceOf(p.exchange);
      final r = p.roi(cur);
      if (r > p.peakRoi) p.peakRoi = r;

      if (r <= p.slRoi) {
        pendingClose.add(MapEntry(p, 'وقف خسارة (-50%)'));
        continue;
      }

      if (trendProfitBoost && r >= p.targetRoi * 0.9) {
        final mult = stopRecoveryPool > 0 ? 1.5 : 1.25;
        final nextT = (p.targetRoi * mult).clamp(200.0, 1200.0);
        if (nextT > p.targetRoi) {
          p.targetRoi = double.parse(nextT.toStringAsFixed(1));
          p.extended = true;
        }
      }

      if (p.extended && p.peakRoi >= 200.0 && (p.peakRoi - r) >= 25.0) {
        pendingClose.add(MapEntry(p, 'ربح مضاعف مؤمّن'));
      }
    }

    for (final e in pendingClose) {
      _closePosition(e.key, reason: e.value);
    }
  }

  List<MarketCoin> get filteredCoins {
    final q = searchQuery.trim().toLowerCase();
    final list = coins.where((c) {
      if (c.isStableOrDead) return false;
      if (q.isEmpty) return true;
      return c.symbol.toLowerCase().contains(q) || c.name.toLowerCase().contains(q);
    }).toList();
    list.sort((a, b) => b.score.compareTo(a.score));
    return list;
  }

  MarketCoin? get bestHighAccuracyCoin {
    final high = filteredCoins.where((c) => c.aiSuccessPct >= 78.0).toList();
    if (high.isNotEmpty) return high.first;
    return filteredCoins.isNotEmpty ? filteredCoins.first : null;
  }

  void _openPosition(MarketCoin c, {bool isAuto = false, bool silent = false}) {
    final useMargin = min(marginPerTrade, capitalUsdt);
    if (useMargin <= 0.5) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('رصيد رأس المال غير كافٍ لفتح صفقة جديدة')),
        );
      }
      return;
    }

    final entry = c.priceOf(selectedEx);
    final initTarget = stopRecoveryPool > 0 ? 220.0 : 200.0;

    setState(() {
      positions.insert(
        0,
        ActivePosition(
          id: '${DateTime.now().microsecondsSinceEpoch}',
          exchange: selectedEx,
          symbol: c.symbol,
          name: c.name,
          side: c.side,
          tf: timeframe,
          entryPrice: entry,
          leverage: leverage,
          marginUsdt: useMargin,
          slRoi: -50.0,
          targetRoi: initTarget,
          isAutoOpened: isAuto,
          openedAt: DateTime.now(),
        ),
      );
      if (isAuto) {
        learningNotes.insert(
          0,
          '🤖 فتح تلقائي: ${c.symbol} (${c.side} ${timeframe}) بنجاح AI ${c.aiSuccessPct}% وسعر \$${formatPrice(entry)}.',
        );
      }
    });

    if (!silent && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم فتح ${c.side} على ${c.symbol} (${selectedEx.title}) بسعر \$${formatPrice(entry)} | هامش ${useMargin.toStringAsFixed(2)}\$'),
          backgroundColor: c.side == 'LONG' ? Colors.green[800] : Colors.red[800],
        ),
      );
    }
  }

  void _closePosition(ActivePosition pos, {String reason = 'إغلاق يدوي'}) {
    final coin = coins.firstWhere((c) => c.symbol == pos.symbol, orElse: () => coins.first);
    final exitP = coin.priceOf(pos.exchange);
    double r = pos.roi(exitP);
    if (reason.contains('وقف خسارة')) r = max(r, pos.slRoi);
    final pnl = (r / 100.0) * pos.marginUsdt;

    setState(() {
      positions.removeWhere((x) => x.id == pos.id);
      capitalUsdt = max(0.0, capitalUsdt + pnl);

      String lessonText;
      if (pnl > 0) {
        if (stopRecoveryPool > 0) {
          final recovered = min(stopRecoveryPool, pnl);
          stopRecoveryPool = max(0.0, stopRecoveryPool - pnl);
          lessonText = 'صفقة رابحة (${r.toStringAsFixed(1)}%) في ${pos.side} على ${pos.tf}: تعويض ${recovered.toStringAsFixed(2)}\$ من صندوق الستوب، ورأس المال أصبح ${capitalUsdt.toStringAsFixed(2)}\$.';
        } else {
          lessonText = 'صفقة رابحة (${r.toStringAsFixed(1)}%) في ${pos.side} على ${pos.tf}: تعزيز ثقة الزخم في نفس الاتجاه.';
        }
        if (selfLearningEnabled) {
          adaptFactor = (adaptFactor + 0.02).clamp(0.40, 1.50);
        }
      } else {
        stopRecoveryPool += pnl.abs();
        lessonText = 'إغلاق على ستوب ${r.toStringAsFixed(1)}% في ${pos.symbol} (${pos.tf}): إضافة ${pnl.abs().toStringAsFixed(2)}\$ لصندوق التعويض وتخفيف معامل التكيف لتفادي الإشارات المتأخرة.';
        if (selfLearningEnabled) {
          adaptFactor = (adaptFactor - 0.03).clamp(0.40, 1.50);
        }
      }

      final log = ClosedTradeLog(
        symbol: pos.symbol,
        name: pos.name,
        exchange: pos.exchange,
        side: pos.side,
        tf: pos.tf,
        entryPrice: pos.entryPrice,
        exitPrice: exitP,
        leverage: pos.leverage,
        marginUsdt: pos.marginUsdt,
        roiPct: r,
        pnlUsdt: pnl,
        reason: reason,
        lesson: lessonText,
        closedAt: DateTime.now(),
      );
      closedTrades.insert(0, log);
      learningNotes.insert(0, '${log.isWin ? "✅" : "❌"} ${log.symbol} (${log.side} ${log.tf}):${log.lesson}');
      alertDismissed = false;
    });
  }

  int get winsCount => closedTrades.where((e) => e.isWin).length;
  int get lossesCount => closedTrades.length - winsCount;
  double get winRate => closedTrades.isEmpty ? 0.0 : (winsCount / closedTrades.length) * 100.0;

  Future<void> _copyLogJson() async {
    await Clipboard.setData(
      ClipboardData(
        text: jsonEncode({
          'capital_usdt': double.parse(capitalUsdt.toStringAsFixed(2)),
          'stop_recovery_pool_usdt': double.parse(stopRecoveryPool.toStringAsFixed(2)),
          'win_rate_pct': double.parse(winRate.toStringAsFixed(1)),
          'adapt_factor': adaptFactor,
          'auto_trade': autoTradeEnabled,
          'trades': closedTrades.take(100).map((e) => e.toJson()).toList(),
        }),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ السجل الكامل للتحليل')),
    );
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _ws?.close();
    _marketSyncTimer?.cancel();
    _tickTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = filteredCoins;
    final alertCoin = bestHighAccuracyCoin;

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF131820),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Ayman Crypto Pro ⚡', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              Text(
                'رأس المال: ${capitalUsdt.toStringAsFixed(2)}\$ | تلقائي: ${autoTradeEnabled ? "ON" : "OFF"} | ${selectedEx.title}',
                style: const TextStyle(fontSize: 10.5, color: Color(0xFFFCD535)),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'فتح تلقائي للصفقات',
              icon: Icon(
                Icons.smart_toy,
                color: autoTradeEnabled ? Colors.greenAccent : Colors.white38,
              ),
              onPressed: () {
                setState(() {
                  autoTradeEnabled = !autoTradeEnabled;
                  if (autoTradeEnabled) _runAutoOpenEngine();
                });
              },
            ),
            DropdownButton<Exchange>(
              value: selectedEx,
              dropdownColor: const Color(0xFF1E2329),
              underline: const SizedBox.shrink(),
              items: Exchange.values
                  .map((e) => DropdownMenuItem(value: e, child: Text(e.title, style: const TextStyle(fontSize: 12))))
                  .toList(),
              onChanged: (e) {
                if (e != null) {
                  setState(() {
                    selectedEx = e;
                    for (final c in coins) {
                      _computeCoinMetrics(c);
                    }
                  });
                }
              },
            ),
            Switch(
              value: botRunning,
              activeColor: Colors.greenAccent,
              onChanged: (v) => setState(() => botRunning = v),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            indicatorColor: const Color(0xFFFCD535),
            labelColor: const Color(0xFFFCD535),
            unselectedLabelColor: Colors.white60,
            tabs: [
              const Tab(text: 'سكالبينج سريع'),
              Tab(text: 'صفقاتي النشطة (${positions.length})'),
              const Tab(text: 'التعلم الذكي'),
              const Tab(text: 'التكيف والمنصات'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (!alertDismissed && alertCoin != null && alertCoin.aiSuccessPct >= 75.0)
              Dismissible(
                key: ValueKey('alert_${alertCoin.symbol}_${alertCoin.side}'),
                onDismissed: (_) => setState(() => alertDismissed = true),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF12291E),
                    border: Border(bottom: BorderSide(color: Colors.greenAccent.withOpacity(0.45))),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.bolt, color: Colors.greenAccent, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'فرصة عالية الدقة: ${alertCoin.symbol} (${alertCoin.side}) • نجاح AI ${alertCoin.aiSuccessPct}%',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.greenAccent),
                            ),
                            Text(
                              'سعر ${selectedEx.title}: \$${formatPrice(alertCoin.priceOf(selectedEx))} | صعود ${alertCoin.upwardProb}% | RSI${alertCoin.rsi}',
                              style: const TextStyle(fontSize: 11, color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFCD535)),
                        onPressed: () => _openPosition(alertCoin),
                        child: const Text('دخول', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 11)),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildScalpingListTab(list),
                  _buildActiveAndHistoryTab(),
                  _buildSmartLearningTab(),
                  _buildAdaptationTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScalpingListTab(List<MarketCoin> list) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'بحث سريع في جميع العملات (BTC, ETH, SOL, PEPE, SUI, KAIA, SOSO)...',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              filled: true,
              fillColor: const Color(0xFF171C24),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
            onChanged: (v) => setState(() => searchQuery = v),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            children: timeframes.map((tf) {
              final active = tf == timeframe;
              return Padding(
                padding: const EdgeInsets.only(left: 6),
                child: ChoiceChip(
                  label: Text('ف


cd ~/crypto-futures-app && cat << 'EOF' > lib/main.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const AymanCryptoProApp());

class AymanCryptoProApp extends StatelessWidget {
  const AymanCryptoProApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ayman Crypto Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0E11),
        cardColor: const Color(0xFF171C24),
        primaryColor: const Color(0xFFFCD535),
      ),
      home: const Directionality(textDirection: TextDirection.rtl, child: ProTerminalScreen()),
    );
  }
}

enum Exchange { binance, bybit, okx }

extension ExchangeExt on Exchange {
  String get title => switch (this) {
        Exchange.binance => 'Binance',
        Exchange.bybit => 'Bybit',
        Exchange.okx => 'OKX',
      };
}

String formatPrice(double p) {
  if (p <= 0) return '0.00';
  if (p >= 1000) return p.toStringAsFixed(2);
  if (p >= 10) return p.toStringAsFixed(3);
  if (p >= 1) return p.toStringAsFixed(4);
  if (p >= 0.01) return p.toStringAsFixed(6);
  return p.toStringAsFixed(8);
}

class MarketCoin {
  final String symbol;
  final String name;
  final String okxInstId;
  double price;
  final Map<Exchange, double> exPrices;
  double change24h;
  double volume24h;
  double rsi;
  double aiSuccessPct;
  double upwardProb;
  String side;
  double score;

  MarketCoin({
    required this.symbol,
    required this.name,
    required this.okxInstId,
    required this.price,
    required this.change24h,
    required this.volume24h,
    required this.rsi,
    required this.aiSuccessPct,
    required this.upwardProb,
    required this.side,
    required this.score,
  }) : exPrices = {
          Exchange.binance: price,
          Exchange.bybit: price,
          Exchange.okx: price,
        };

  double priceOf(Exchange ex) => exPrices[ex] ?? price;

  void setPriceOf(Exchange ex, double val) {
    if (val <= 0) return;
    exPrices[ex] = val;
    price = val;
  }

  bool get isStableOrDead =>
      const {'USDTUSDT', 'USDCUSDT', 'FDUSDUSDT', 'DAIUSDT', 'USDEUSDT', 'PYUSDUSDT', 'USDGUSDT', 'USYCUSDT', 'UUSDT'}.contains(symbol) ||
      change24h.abs() < 0.15;
}

class ActivePosition {
  final String id;
  final Exchange exchange;
  final String symbol;
  final String name;
  final String side;
  final String tf;
  final double entryPrice;
  final double leverage;
  final double marginUsdt;
  final double slRoi;
  double targetRoi;
  double peakRoi;
  bool extended;
  final bool isAutoOpened;
  final DateTime openedAt;

  ActivePosition({
    required this.id,
    required this.exchange,
    required this.symbol,
    required this.name,
    required this.side,
    required this.tf,
    required this.entryPrice,
    required this.leverage,
    required this.marginUsdt,
    this.slRoi = -50.0,
    this.targetRoi = 200.0,
    this.peakRoi = 0.0,
    this.extended = false,
    this.isAutoOpened = false,
    required this.openedAt,
  });

  double roi(double cur) {
    if (entryPrice <= 0 || cur <= 0) return 0.0;
    final raw = side == 'LONG' ? (cur - entryPrice) / entryPrice : (entryPrice - cur) / entryPrice;
    return raw * leverage * 100.0;
  }

  double pnl(double cur) => (roi(cur) / 100.0) * marginUsdt;

  double progressToTarget(double cur) {
    final r = roi(cur);
    if (r <= 0 || targetRoi <= 0) return 0.0;
    return ((r / targetRoi) * 100.0).clamp(0.0, 150.0);
  }
}

class ClosedTradeLog {
  final String symbol;
  final String name;
  final Exchange exchange;
  final String side;
  final String tf;
  final double entryPrice;
  final double exitPrice;
  final double leverage;
  final double marginUsdt;
  final double roiPct;
  final double pnlUsdt;
  final String reason;
  final String lesson;
  final DateTime closedAt;

  ClosedTradeLog({
    required this.symbol,
    required this.name,
    required this.exchange,
    required this.side,
    required this.tf,
    required this.entryPrice,
    required this.exitPrice,
    required this.leverage,
    required this.marginUsdt,
    required this.roiPct,
    required this.pnlUsdt,
    required this.reason,
    required this.lesson,
    required this.closedAt,
  });

  bool get isWin => pnlUsdt > 0;

  Map<String, dynamic> toJson() => {
        'exchange': exchange.title,
        'symbol': symbol,
        'side': side,
        'tf': tf,
        'entry': entryPrice,
        'exit': exitPrice,
        'lev': leverage,
        'margin': marginUsdt,
        'roi_pct': double.parse(roiPct.toStringAsFixed(2)),
        'pnl_usdt': double.parse(pnlUsdt.toStringAsFixed(2)),
        'reason': reason,
        'lesson': lesson,
        'closed_at': closedAt.toIso8601String(),
      };
}

class ProTerminalScreen extends StatefulWidget {
  const ProTerminalScreen({super.key});

  @override
  State<ProTerminalScreen> createState() => _ProTerminalScreenState();
}

class _ProTerminalScreenState extends State<ProTerminalScreen> {
  WebSocket? _ws;
  StreamSubscription? _wsSub;
  Timer? _marketSyncTimer;
  Timer? _tickTimer;
  DateTime? _lastAutoOpenAt;

  Exchange selectedEx = Exchange.binance;
  final Map<Exchange, bool> isLiveAccount = {
    Exchange.binance: true,
    Exchange.bybit: true,
    Exchange.okx: true,
  };

  bool botRunning = true;
  bool autoTradeEnabled = true;
  bool selfLearningEnabled = true;
  bool trendProfitBoost = true;
  bool alertDismissed = false;

  String timeframe = '15m';
  final List<String> timeframes = ['1m', '5m', '15m', '30m', '60m'];
  String searchQuery = '';

  double capitalUsdt = 50.0;
  double marginPerTrade = 10.0;
  double leverage = 20.0;
  double adaptFactor = 0.85;
  double stopRecoveryPool = 0.0;
  int maxAutoPositions = 6;

  final List<String> learningNotes = [
    'تهيئة محرك التعلم الذكي برأس مال 50.00\$: حد الستوب -50%، الهدف الأساسي +200% يتضاعف مع استمرار الاتجاه لتعويض الستوب.',
  ];

  final List<MarketCoin> coins = [
    MarketCoin(symbol: 'BTCUSDT', name: 'Bitcoin (BTC)', okxInstId: 'BTC-USDT-SWAP', price: 88500.0, change24h: 2.60, volume24h: 1950000000, rsi: 61.2, aiSuccessPct: 84.0, upwardProb: 75.0, side: 'LONG', score: 93.0),
    MarketCoin(symbol: 'ETHUSDT', name: 'Ethereum (ETH)', okxInstId: 'ETH-USDT-SWAP', price: 3120.0, change24h: 1.65, volume24h: 980000000, rsi: 58.4, aiSuccessPct: 79.0, upwardProb: 69.0, side: 'LONG', score: 87.5),
    MarketCoin(symbol: 'SOLUSDT', name: 'Solana (SOL)', okxInstId: 'SOL-USDT-SWAP', price: 145.20, -2.40, volume24h: 690000000, rsi: 38.5, aiSuccessPct: 81.5, upwardProb: 31.0, side: 'SHORT', score: 90.0),
    MarketCoin(symbol: 'BNBUSDT', name: 'BNB (BNB)', okxInstId: 'BNB-USDT-SWAP', price: 612.0, 1.75, volume24h: 430000000, rsi: 57.9, aiSuccessPct: 77.5, upwardProb: 68.5, side: 'LONG', score: 85.0),
    MarketCoin(symbol: 'XRPUSDT', name: 'XRP (XRP)', okxInstId: 'XRP-USDT-SWAP', price: 1.42, -1.95, volume24h: 550000000, rsi: 40.1, aiSuccessPct: 76.5, upwardProb: 36.0, side: 'SHORT', score: 82.5),
    MarketCoin(symbol: 'PEPEUSDT', name: 'Pepe (PEPE)', okxInstId: 'PEPE-USDT-SWAP', price: 0.0000142, 5.80, volume24h: 510000000, rsi: 66.8, aiSuccessPct: 86.0, upwardProb: 80.0, side: 'LONG', score: 95.0),
    MarketCoin(symbol: 'DOGEUSDT', name: 'Dogecoin (DOGE)', okxInstId: 'DOGE-USDT-SWAP', price: 0.245, 3.20, volume24h: 470000000, rsi: 62.5, aiSuccessPct: 80.5, upwardProb: 73.0, side: 'LONG', score: 88.0),
    MarketCoin(symbol: 'SUIUSDT', name: 'Sui (SUI)', okxInstId: 'SUI-USDT-SWAP', price: 3.45, 4.35, volume24h: 360000000, rsi: 64.0, aiSuccessPct: 83.0, upwardProb: 76.5, side: 'LONG', score: 91.5),
    MarketCoin(symbol: 'UNIUSDT', name: 'Uniswap (UNI)', okxInstId: 'UNI-USDT-SWAP', price: 9.80, 2.15, volume24h: 210000000, rsi: 59.1, aiSuccessPct: 78.0, upwardProb: 68.0, side: 'LONG', score: 84.5),
    MarketCoin(symbol: 'LDOUSDT', name: 'Lido DAO (LDO)', okxInstId: 'LDO-USDT-SWAP', price: 1.54, -1.80, volume24h: 165000000, rsi: 41.2, aiSuccessPct: 75.5, upwardProb: 38.0, side: 'SHORT', score: 80.0),
    MarketCoin(symbol: 'GRTUSDT', name: 'The Graph (GRT)', okxInstId: 'GRT-USDT-SWAP', price: 0.215, 2.50, volume24h: 145000000, rsi: 58.7, aiSuccessPct: 77.0, upwardProb: 67.5, side: 'LONG', score: 82.0),
    MarketCoin(symbol: 'KAIAUSDT', name: 'Kaia (KAIA)', okxInstId: 'KAIA-USDT-SWAP', price: 0.168, 3.40, volume24h: 155000000, rsi: 61.8, aiSuccessPct: 79.5, upwardProb: 71.0, side: 'LONG', score: 85.5),
    MarketCoin(symbol: 'SOSOUSDT', name: 'SoSoValue (SOSO)', okxInstId: 'SOSO-USDT-SWAP', price: 0.68, 4.90, volume24h: 130000000, rsi: 63.4, aiSuccessPct: 81.0, upwardProb: 74.0, side: 'LONG', score: 87.0),
    MarketCoin(symbol: 'ZROUSDT', name: 'LayerZero (ZRO)', okxInstId: 'ZRO-USDT-SWAP', price: 3.92, 2.85, volume24h: 190000000, rsi: 59.8, aiSuccessPct: 78.5, upwardProb: 69.5, side: 'LONG', score: 84.0),
    MarketCoin(symbol: 'AEROUSDT', name: 'Aerodrome (AERO)', okxInstId: 'AERO-USDT-SWAP', price: 1.18, 3.65, volume24h: 140000000, rsi: 62.0, aiSuccessPct: 80.0, upwardProb: 72.0, side: 'LONG', score: 86.0),
    MarketCoin(symbol: 'SENTUSDT', name: 'Sentient (SENT)', okxInstId: 'SENT-USDT-SWAP', price: 0.048, 2.70, volume24h: 120000000, rsi: 57.5, aiSuccessPct: 76.0, upwardProb: 66.5, side: 'LONG', score: 81.0),
    MarketCoin(symbol: 'ZBCNUSDT', name: 'Zebec (ZBCN)', okxInstId: 'ZBCN-USDT-SWAP', price: 0.0024, 1.95, volume24h: 110000000, rsi: 56.2, aiSuccessPct: 75.0, upwardProb: 64.5, side: 'LONG', score: 79.5),
    MarketCoin(symbol: 'JASMYUSDT', name: 'JasmyCoin (JASMY)', okxInstId: 'JASMY-USDT-SWAP', price: 0.0245, -2.20, volume24h: 175000000, rsi: 39.4, aiSuccessPct: 77.0, upwardProb: 35.5, side: 'SHORT', score: 81.5),
    MarketCoin(symbol: 'NEARUSDT', name: 'Near (NEAR)', okxInstId: 'NEAR-USDT-SWAP', price: 5.15, 2.80, volume24h: 240000000, rsi: 60.4, aiSuccessPct: 78.5, upwardProb: 70.0, side: 'LONG', score: 85.0),
    MarketCoin(symbol: 'APTUSDT', name: 'Aptos (APT)', okxInstId: 'APT-USDT-SWAP', price: 9.85, 2.05, volume24h: 205000000, rsi: 57.8, aiSuccessPct: 76.5, upwardProb: 66.0, side: 'LONG', score: 82.0),
    MarketCoin(symbol: 'ARBUSDT', name: 'Arbitrum (ARB)', okxInstId: 'ARB-USDT-SWAP', price: 0.92, -1.55, volume24h: 185000000, rsi: 42.0, aiSuccessPct: 75.0, upwardProb: 39.0, side: 'SHORT', score: 79.0),
    MarketCoin(symbol: 'LINKUSDT', name: 'Chainlink (LINK)', okxInstId: 'LINK-USDT-SWAP', price: 18.90, 2.10, volume24h: 250000000, rsi: 58.9, aiSuccessPct: 77.5, upwardProb: 67.5, side: 'LONG', score: 83.5),
    MarketCoin(symbol: 'AVAXUSDT', name: 'Avalanche (AVAX)', okxInstId: 'AVAX-USDT-SWAP', price: 28.40, -1.70, volume24h: 225000000, rsi: 41.5, aiSuccessPct: 75.5, upwardProb: 38.5, side: 'SHORT', score: 80.5),
    MarketCoin(symbol: 'ADAUSDT', name: 'Cardano (ADA)', okxInstId: 'ADA-USDT-SWAP', price: 0.78, -1.35, volume24h: 215000000, rsi: 43.2, aiSuccessPct: 74.0, upwardProb: 41.0, side: 'SHORT', score: 78.0),
    MarketCoin(symbol: 'LTCUSDT', name: 'Litecoin (LTC)', okxInstId: 'LTC-USDT-SWAP', price: 96.40, 1.45, volume24h: 265000000, rsi: 56.7, aiSuccessPct: 76.0, upwardProb: 65.0, side: 'LONG', score: 82.5),
    MarketCoin(symbol: 'AAVEUSDT', name: 'Aave (AAVE)', okxInstId: 'AAVE-USDT-SWAP', price: 178.0, -1.85, volume24h: 180000000, rsi: 40.8, aiSuccessPct: 75.5, upwardProb: 37.5, side: 'SHORT', score: 80.0),
  ];

  final List<ActivePosition> positions = [];
  final List<ClosedTradeLog> closedTrades = [];

  @override
  void initState() {
    super.initState();
    for (final c in coins) {
      _computeCoinMetrics(c);
    }
    _syncLiveMarketsAndExpandCoins();
    _connectAllTickersWs();

    _marketSyncTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (mounted && botRunning) _syncLiveMarketsAndExpandCoins();
    });

    _tickTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !botRunning) return;
      setState(() {
        for (final c in coins) {
          _computeCoinMetrics(c);
        }
        _checkPositionsRules();
        _runAutoOpenEngine();
      });
    });
  }

  Future<void> _connectAllTickersWs() async {
    const url = 'wss://fstream.binance.com/ws/!ticker@arr';
    try {
      await _wsSub?.cancel();
      await _ws?.close();
      final socket = await WebSocket.connect(url);
      if (!mounted) {
        await socket.close();
        return;
      }
      _ws = socket;
      _wsSub = socket.listen(
        (raw) {
          final decoded = jsonDecode(raw.toString());
          if (decoded is! List || !mounted) return;
          final liveMap = <String, Map<String, double>>{};
          for (final item in decoded) {
            if (item is! Map) continue;
            final sym = item['s']?.toString() ?? '';
            if (!sym.endsWith('USDT')) continue;
            final p = double.tryParse(item['c']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['P']?.toString() ?? '') ?? 0.0;
            final vol = double.tryParse(item['q']?.toString() ?? '') ?? 0.0;
            if (p > 0) liveMap[sym] = {'p': p, 'c': chg, 'v': vol};
          }
          if (liveMap.isEmpty) return;

          setState(() {
            for (final c in coins) {
              final m = liveMap[c.symbol];
              if (m != null) {
                final lp = m['p']!;
                c.setPriceOf(Exchange.binance, lp);
                c.exPrices[Exchange.bybit] = lp * 1.0002;
                c.exPrices[Exchange.okx] = lp * 0.9998;
                c.change24h = m['c']!;
                if (m['v']! > 0) c.volume24h = m['v']!;
                _computeCoinMetrics(c);
              }
            }
            _checkPositionsRules();
            _runAutoOpenEngine();
          });
        },
        onError: (_) => Future.delayed(const Duration(seconds: 4), _connectAllTickersWs),
        onDone: () {
          if (mounted) Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
        },
      );
    } catch (_) {
      if (mounted) Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
    }
  }

  Future<void> _syncLiveMarketsAndExpandCoins() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final bybitPrices = <String, double>{};
      final okxPrices = <String, double>{};

      final bReq = await client.getUrl(Uri.parse('https://api.bybit.com/v5/market/tickers?category=linear'));
      final bRes = await bReq.close();
      if (bRes.statusCode == 200) {
        final bBody = await bRes.transform(utf8.decoder).join();
        final bJson = jsonDecode(bBody);
        final bResult = bJson is Map ? bJson['result'] : null;
        final bList = bResult is Map ? bResult['list'] : null;
        if (bList is List) {
          for (final item in bList) {
            if (item is! Map) continue;
            final sym = item['symbol']?.toString() ?? '';
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            if (sym.isNotEmpty && lp > 0) bybitPrices[sym] = lp;
          }
        }
      }

      final oReq = await client.getUrl(Uri.parse('https://www.okx.com/api/v5/market/tickers?instType=SWAP'));
      final oRes = await oReq.close();
      if (oRes.statusCode == 200) {
        final oBody = await oRes.transform(utf8.decoder).join();
        final oJson = jsonDecode(oBody);
        final oData = oJson is Map ? oJson['data'] : null;
        if (oData is List) {
          for (final item in oData) {
            if (item is! Map) continue;
            final inst = item['instId']?.toString() ?? '';
            final lp = double.tryParse(item['last']?.toString() ?? '') ?? 0.0;
            if (inst.isNotEmpty && lp > 0) okxPrices[inst] = lp;
          }
        }
      }

      final fReq = await client.getUrl(Uri.parse('https://fapi.binance.com/fapi/v1/ticker/24hr'));
      final fRes = await fReq.close();
      if (fRes.statusCode == 200) {
        final fBody = await fRes.transform(utf8.decoder).join();
        final fList = jsonDecode(fBody);
        if (fList is List && mounted) {
          final existingBySym = {for (final c in coins) c.symbol: c};
          final extraCandidates = <MarketCoin>[];

          for (final item in fList) {
            if (item is! Map) continue;
            final sym = item['symbol']?.toString() ?? '';
            if (!sym.endsWith('USDT')) continue;
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['priceChangePercent']?.toString() ?? '') ?? 0.0;
            final vol = double.tryParse(item['quoteVolume']?.toString() ?? '') ?? 0.0;
            if (lp <= 0) continue;

            final found = existingBySym[sym];
            if (found != null) {
              found.setPriceOf(Exchange.binance, lp);
              found.exPrices[Exchange.bybit] = bybitPrices[sym] ?? lp;
              final baseTick = sym.replaceAll('USDT', '');
              final okxKey = '$baseTick-USDT-SWAP';
              found.exPrices[Exchange.okx] = okxPrices[okxKey] ?? lp;
              found.change24h = chg;
              if (vol > 0) found.volume24h = vol;
              _computeCoinMetrics(found);
            } else if (vol >= 15000000 && coins.length + extraCandidates.length < 120) {
              final baseTick = sym.replaceAll('USDT', '');
              final okxKey = '$baseTick-USDT-SWAP';
              final newCoin = MarketCoin(
                symbol: sym,
                name: '$baseTick ($baseTick)',
                okxInstId: okxKey,
                price: lp,
                change24h: chg,
                volume24h: vol,
                rsi: 50.0,
                aiSuccessPct: 70.0,
                upwardProb: 50.0,
                side: chg >= 0 ? 'LONG' : 'SHORT',
                score: 60.0,
              );
              newCoin.setPriceOf(Exchange.binance, lp);
              newCoin.exPrices[Exchange.bybit] = bybitPrices[sym] ?? lp;
              newCoin.exPrices[Exchange.okx] = okxPrices[okxKey] ?? lp;
              _computeCoinMetrics(newCoin);
              if (!newCoin.isStableOrDead) extraCandidates.add(newCoin);
            }
          }

          setState(() {
            for (final c in coins) {
              if (bybitPrices.containsKey(c.symbol)) c.exPrices[Exchange.bybit] = bybitPrices[c.symbol]!;
              if (okxPrices.containsKey(c.okxInstId)) c.exPrices[Exchange.okx] = okxPrices[c.okxInstId]!;
            }
            if (extraCandidates.isNotEmpty) {
              coins.addAll(extraCandidates);
            }
          });
        }
      }
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  void _computeCoinMetrics(MarketCoin c) {
    if (c.isStableOrDead) {
      c.upwardProb = 50.0;
      c.rsi = 50.0;
      c.aiSuccessPct = 50.0;
      c.side = 'LONG';
      c.score = 10.0;
      return;
    }
    final tfWeight = {'1m': 1.18, '5m': 1.08, '15m': 1.00, '30m': 0.94, '60m': 0.88}[timeframe] ?? 1.0;
    final up = (52.0 + (c.change24h * 3.3 * tfWeight * adaptFactor)).clamp(15.0, 94.0);
    c.upwardProb = double.parse(up.toStringAsFixed(1));
    c.rsi = double.parse((50.0 + (c.change24h * 2.4 * tfWeight)).clamp(22.0, 79.0).toStringAsFixed(1));

    if (c.upwardProb >= 55.0) {
      c.side = 'LONG';
    } else if (c.upwardProb <= 45.0) {
      c.side = 'SHORT';
    } else {
      c.side = c.change24h >= 0 ? 'LONG' : 'SHORT';
    }

    final dirStrength = (c.upwardProb - 50.0).abs() * 1.4;
    final volBonus = min(16.0, c.volume24h / 90000000.0);
    final winBonus = (winRate - 50.0) * 0.25;
    c.aiSuccessPct = double.parse((58.0 + dirStrength + volBonus + winBonus).clamp(54.0, 96.5).toStringAsFixed(1));
    c.score = double.parse((c.aiSuccessPct + min(15.0, c.volume24h / 120000000.0)).clamp(20.0, 99.5).toStringAsFixed(1));
  }

  /// محرك الفتح التلقائي للصفقات عالية الدقة
  void _runAutoOpenEngine() {
    if (!botRunning || !autoTradeEnabled) return;
    if (positions.length >= maxAutoPositions) return;

    final now = DateTime.now();
    if (_lastAutoOpenAt != null && now.difference(_lastAutoOpenAt!).inSeconds < 8) {
      return;
    }

    final candidates = filteredCoins.where((c) {
      if (c.aiSuccessPct < 78.0) return false;
      final alreadyOpen = positions.any((p) => p.symbol == c.symbol && p.exchange == selectedEx);
      return !alreadyOpen;
    }).toList();

    if (candidates.isEmpty) return;

    final best = candidates.first;
    final useMargin = min(marginPerTrade, capitalUsdt);
    if (useMargin < 1.0) return;

    _lastAutoOpenAt = now;
    _openPosition(best, isAuto: true, silent: true);
  }

  void _checkPositionsRules() {
    final pendingClose = <MapEntry<ActivePosition, String>>[];
    for (final p in positions) {
      final coin = coins.firstWhere((c) => c.symbol == p.symbol, orElse: () => coins.first);
      final cur = coin.priceOf(p.exchange);
      final r = p.roi(cur);
      if (r > p.peakRoi) p.peakRoi = r;

      if (r <= p.slRoi) {
        pendingClose.add(MapEntry(p, 'وقف خسارة (-50%)'));
        continue;
      }

      if (trendProfitBoost && r >= p.targetRoi * 0.9) {
        final mult = stopRecoveryPool > 0 ? 1.5 : 1.25;
        final nextT = (p.targetRoi * mult).clamp(200.0, 1200.0);
        if (nextT > p.targetRoi) {
          p.targetRoi = double.parse(nextT.toStringAsFixed(1));
          p.extended = true;
        }
      }

      if (p.extended && p.peakRoi >= 200.0 && (p.peakRoi - r) >= 25.0) {
        pendingClose.add(MapEntry(p, 'ربح مضاعف مؤمّن'));
      }
    }

    for (final e in pendingClose) {
      _closePosition(e.key, reason: e.value);
    }
  }

  List<MarketCoin> get filteredCoins {
    final q = searchQuery.trim().toLowerCase();
    final list = coins.where((c) {
      if (c.isStableOrDead) return false;
      if (q.isEmpty) return true;
      return c.symbol.toLowerCase().contains(q) || c.name.toLowerCase().contains(q);
    }).toList();
    list.sort((a, b) => b.score.compareTo(a.score));
    return list;
  }

  MarketCoin? get bestHighAccuracyCoin {
    final high = filteredCoins.where((c) => c.aiSuccessPct >= 78.0).toList();
    if (high.isNotEmpty) return high.first;
    return filteredCoins.isNotEmpty ? filteredCoins.first : null;
  }

  void _openPosition(MarketCoin c, {bool isAuto = false, bool silent = false}) {
    final useMargin = min(marginPerTrade, capitalUsdt);
    if (useMargin <= 0.5) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('رصيد رأس المال غير كافٍ لفتح صفقة جديدة')),
        );
      }
      return;
    }

    final entry = c.priceOf(selectedEx);
    final initTarget = stopRecoveryPool > 0 ? 220.0 : 200.0;

    setState(() {
      positions.insert(
        0,
        ActivePosition(
          id: '${DateTime.now().microsecondsSinceEpoch}',
          exchange: selectedEx,
          symbol: c.symbol,
          name: c.name,
          side: c.side,
          tf: timeframe,
          entryPrice: entry,
          leverage: leverage,
          marginUsdt: useMargin,
          slRoi: -50.0,
          targetRoi: initTarget,
          isAutoOpened: isAuto,
          openedAt: DateTime.now(),
        ),
      );
      if (isAuto) {
        learningNotes.insert(
          0,
          '🤖 فتح تلقائي: ${c.symbol} (${c.side} ${timeframe}) بنجاح AI ${c.aiSuccessPct}% وسعر \$${formatPrice(entry)}.',
        );
      }
    });

    if (!silent && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم فتح ${c.side} على ${c.symbol} (${selectedEx.title}) بسعر \$${formatPrice(entry)} | هامش ${useMargin.toStringAsFixed(2)}\$'),
          backgroundColor: c.side == 'LONG' ? Colors.green[800] : Colors.red[800],
        ),
      );
    }
  }

  void _closePosition(ActivePosition pos, {String reason = 'إغلاق يدوي'}) {
    final coin = coins.firstWhere((c) => c.symbol == pos.symbol, orElse: () => coins.first);
    final exitP = coin.priceOf(pos.exchange);
    double r = pos.roi(exitP);
    if (reason.contains('وقف خسارة')) r = max(r, pos.slRoi);
    final pnl = (r / 100.0) * pos.marginUsdt;

    setState(() {
      positions.removeWhere((x) => x.id == pos.id);
      capitalUsdt = max(0.0, capitalUsdt + pnl);

      String lessonText;
      if (pnl > 0) {
        if (stopRecoveryPool > 0) {
          final recovered = min(stopRecoveryPool, pnl);
          stopRecoveryPool = max(0.0, stopRecoveryPool - pnl);
          lessonText = 'صفقة رابحة (${r.toStringAsFixed(1)}%) في ${pos.side} على ${pos.tf}: تعويض ${recovered.toStringAsFixed(2)}\$ من صندوق الستوب، ورأس المال أصبح ${capitalUsdt.toStringAsFixed(2)}\$.';
        } else {
          lessonText = 'صفقة رابحة (${r.toStringAsFixed(1)}%) في ${pos.side} على ${pos.tf}: تعزيز ثقة الزخم في نفس الاتجاه.';
        }
        if (selfLearningEnabled) {
          adaptFactor = (adaptFactor + 0.02).clamp(0.40, 1.50);
        }
      } else {
        stopRecoveryPool += pnl.abs();
        lessonText = 'إغلاق على ستوب ${r.toStringAsFixed(1)}% في ${pos.symbol} (${pos.tf}): إضافة ${pnl.abs().toStringAsFixed(2)}\$ لصندوق التعويض وتخفيف معامل التكيف لتفادي الإشارات المتأخرة.';
        if (selfLearningEnabled) {
          adaptFactor = (adaptFactor - 0.03).clamp(0.40, 1.50);
        }
      }

      final log = ClosedTradeLog(
        symbol: pos.symbol,
        name: pos.name,
        exchange: pos.exchange,
        side: pos.side,
        tf: pos.tf,
        entryPrice: pos.entryPrice,
        exitPrice: exitP,
        leverage: pos.leverage,
        marginUsdt: pos.marginUsdt,
        roiPct: r,
        pnlUsdt: pnl,
        reason: reason,
        lesson: lessonText,
        closedAt: DateTime.now(),
      );
      closedTrades.insert(0, log);
      learningNotes.insert(0, '${log.isWin ? "✅" : "❌"} ${log.symbol} (${log.side} ${log.tf}):${log.lesson}');
      alertDismissed = false;
    });
  }

  int get winsCount => closedTrades.where((e) => e.isWin).length;
  int get lossesCount => closedTrades.length - winsCount;
  double get winRate => closedTrades.isEmpty ? 0.0 : (winsCount / closedTrades.length) * 100.0;

  Future<void> _copyLogJson() async {
    await Clipboard.setData(
      ClipboardData(
        text: jsonEncode({
          'capital_usdt': double.parse(capitalUsdt.toStringAsFixed(2)),
          'stop_recovery_pool_usdt': double.parse(stopRecoveryPool.toStringAsFixed(2)),
          'win_rate_pct': double.parse(winRate.toStringAsFixed(1)),
          'adapt_factor': adaptFactor,
          'auto_trade': autoTradeEnabled,
          'trades': closedTrades.take(100).map((e) => e.toJson()).toList(),
        }),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ السجل الكامل للتحليل')),
    );
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _ws?.close();
    _marketSyncTimer?.cancel();
    _tickTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = filteredCoins;
    final alertCoin = bestHighAccuracyCoin;

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF131820),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Ayman Crypto Pro ⚡', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              Text(
                'رأس المال: ${capitalUsdt.toStringAsFixed(2)}\$ | تلقائي: ${autoTradeEnabled ? "ON" : "OFF"} | ${selectedEx.title}',
                style: const TextStyle(fontSize: 10.5, color: Color(0xFFFCD535)),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'فتح تلقائي للصفقات',
              icon: Icon(
                Icons.smart_toy,
                color: autoTradeEnabled ? Colors.greenAccent : Colors.white38,
              ),
              onPressed: () {
                setState(() {
                  autoTradeEnabled = !autoTradeEnabled;
                  if (autoTradeEnabled) _runAutoOpenEngine();
                });
              },
            ),
            DropdownButton<Exchange>(
              value: selectedEx,
              dropdownColor: const Color(0xFF1E2329),
              underline: const SizedBox.shrink(),
              items: Exchange.values
                  .map((e) => DropdownMenuItem(value: e, child: Text(e.title, style: const TextStyle(fontSize: 12))))
                  .toList(),
              onChanged: (e) {
                if (e != null) {
                  setState(() {
                    selectedEx = e;
                    for (final c in coins) {
                      _computeCoinMetrics(c);
                    }
                  });
                }
              },
            ),
            Switch(
              value: botRunning,
              activeColor: Colors.greenAccent,
              onChanged: (v) => setState(() => botRunning = v),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            indicatorColor: const Color(0xFFFCD535),
            labelColor: const Color(0xFFFCD535),
            unselectedLabelColor: Colors.white60,
            tabs: [
              const Tab(text: 'سكالبينج سريع'),
              Tab(text: 'صفقاتي النشطة (${positions.length})'),
              const Tab(text: 'التعلم الذكي'),
              const Tab(text: 'التكيف والمنصات'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (!alertDismissed && alertCoin != null && alertCoin.aiSuccessPct >= 75.0)
              Dismissible(
                key: ValueKey('alert_${alertCoin.symbol}_${alertCoin.side}'),
                onDismissed: (_) => setState(() => alertDismissed = true),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF12291E),
                    border: Border(bottom: BorderSide(color: Colors.greenAccent.withOpacity(0.45))),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.bolt, color: Colors.greenAccent, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'فرصة عالية الدقة: ${alertCoin.symbol} (${alertCoin.side}) • نجاح AI ${alertCoin.aiSuccessPct}%',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.greenAccent),
                            ),
                            Text(
                              'سعر ${selectedEx.title}: \$${formatPrice(alertCoin.priceOf(selectedEx))} | صعود ${alertCoin.upwardProb}% | RSI${alertCoin.rsi}',
                              style: const TextStyle(fontSize: 11, color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFCD535)),
                        onPressed: () => _openPosition(alertCoin),
                        child: const Text('دخول', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 11)),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildScalpingListTab(list),
                  _buildActiveAndHistoryTab(),
                  _buildSmartLearningTab(),
                  _buildAdaptationTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScalpingListTab(List<MarketCoin> list) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'بحث سريع في جميع العملات (BTC, ETH, SOL, PEPE, SUI, KAIA, SOSO)...',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              filled: true,
              fillColor: const Color(0xFF171C24),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
            onChanged: (v) => setState(() => searchQuery = v),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            children: timeframes.map((tf) {
              final active = tf == timeframe;
              return Padding(
                padding: const EdgeInsets.only(left: 6),
                child: ChoiceChip(
                  label: Text('ف


cd ~/crypto-futures-app && python3 -c '
p = "lib/main.dart"
s = open(p, encoding="utf-8").read()
old = "final list = decoded is Map ? decoded[\x27result\x27]?[\x27list\x27] : null;"
new = "final res = decoded is Map ? decoded[\x27result\x27] : null; final list = res is Map ? res[\x27list\x27] : null;"
s = s.replace(old, new)
open(p, "w", encoding="utf-8").write(s)
' && git add lib/main.dart && git commit -m "Fix dynamic map lookup on Bybit response" && git push
cd ~/crypto-futures-app && cat << 'EOF' > lib/main.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const AymanCryptoProApp());

class AymanCryptoProApp extends StatelessWidget {
  const AymanCryptoProApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ayman Crypto Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0E11),
        cardColor: const Color(0xFF171C24),
        primaryColor: const Color(0xFFFCD535),
      ),
      home: const Directionality(textDirection: TextDirection.rtl, child: ProTerminalScreen()),
    );
  }
}

enum Exchange { binance, bybit, okx }

extension ExchangeExt on Exchange {
  String get title => switch (this) {
        Exchange.binance => 'Binance',
        Exchange.bybit => 'Bybit',
        Exchange.okx => 'OKX',
      };
}

String formatPrice(double p) {
  if (p <= 0) return '0.00';
  if (p >= 1000) return p.toStringAsFixed(2);
  if (p >= 10) return p.toStringAsFixed(3);
  if (p >= 1) return p.toStringAsFixed(4);
  if (p >= 0.01) return p.toStringAsFixed(6);
  return p.toStringAsFixed(8);
}

class MarketCoin {
  final String symbol;
  final String name;
  final String okxInstId;
  double price;
  final Map<Exchange, double> exPrices;
  double change24h;
  double volume24h;
  double rsi;
  double aiSuccessPct;
  double upwardProb;
  String side;
  double score;

  MarketCoin({
    required this.symbol,
    required this.name,
    required this.okxInstId,
    required this.price,
    required this.change24h,
    required this.volume24h,
    required this.rsi,
    required this.aiSuccessPct,
    required this.upwardProb,
    required this.side,
    required this.score,
  }) : exPrices = {
          Exchange.binance: price,
          Exchange.bybit: price,
          Exchange.okx: price,
        };

  double priceOf(Exchange ex) => exPrices[ex] ?? price;

  void setPriceOf(Exchange ex, double val) {
    if (val <= 0) return;
    exPrices[ex] = val;
    price = val;
  }

  bool get isStableOrDead =>
      const {'USDTUSDT', 'USDCUSDT', 'FDUSDUSDT', 'DAIUSDT', 'USDEUSDT', 'PYUSDUSDT', 'USDGUSDT', 'USYCUSDT', 'UUSDT'}.contains(symbol) ||
      change24h.abs() < 0.15;
}

class ActivePosition {
  final String id;
  final Exchange exchange;
  final String symbol;
  final String name;
  final String side;
  final String tf;
  final double entryPrice;
  final double leverage;
  final double marginUsdt;
  final double slRoi;
  double targetRoi;
  double peakRoi;
  bool extended;
  final bool isAutoOpened;
  final DateTime openedAt;

  ActivePosition({
    required this.id,
    required this.exchange,
    required this.symbol,
    required this.name,
    required this.side,
    required this.tf,
    required this.entryPrice,
    required this.leverage,
    required this.marginUsdt,
    this.slRoi = -50.0,
    this.targetRoi = 200.0,
    this.peakRoi = 0.0,
    this.extended = false,
    this.isAutoOpened = false,
    required this.openedAt,
  });

  double roi(double cur) {
    if (entryPrice <= 0 || cur <= 0) return 0.0;
    final raw = side == 'LONG' ? (cur - entryPrice) / entryPrice : (entryPrice - cur) / entryPrice;
    return raw * leverage * 100.0;
  }

  double pnl(double cur) => (roi(cur) / 100.0) * marginUsdt;

  double progressToTarget(double cur) {
    final r = roi(cur);
    if (r <= 0 || targetRoi <= 0) return 0.0;
    return ((r / targetRoi) * 100.0).clamp(0.0, 150.0);
  }
}

class ClosedTradeLog {
  final String symbol;
  final String name;
  final Exchange exchange;
  final String side;
  final String tf;
  final double entryPrice;
  final double exitPrice;
  final double leverage;
  final double marginUsdt;
  final double roiPct;
  final double pnlUsdt;
  final String reason;
  final String lesson;
  final DateTime closedAt;

  ClosedTradeLog({
    required this.symbol,
    required this.name,
    required this.exchange,
    required this.side,
    required this.tf,
    required this.entryPrice,
    required this.exitPrice,
    required this.leverage,
    required this.marginUsdt,
    required this.roiPct,
    required this.pnlUsdt,
    required this.reason,
    required this.lesson,
    required this.closedAt,
  });

  bool get isWin => pnlUsdt > 0;

  Map<String, dynamic> toJson() => {
        'exchange': exchange.title,
        'symbol': symbol,
        'side': side,
        'tf': tf,
        'entry': entryPrice,
        'exit': exitPrice,
        'lev': leverage,
        'margin': marginUsdt,
        'roi_pct': double.parse(roiPct.toStringAsFixed(2)),
        'pnl_usdt': double.parse(pnlUsdt.toStringAsFixed(2)),
        'reason': reason,
        'lesson': lesson,
        'closed_at': closedAt.toIso8601String(),
      };
}

class ProTerminalScreen extends StatefulWidget {
  const ProTerminalScreen({super.key});

  @override
  State<ProTerminalScreen> createState() => _ProTerminalScreenState();
}

class _ProTerminalScreenState extends State<ProTerminalScreen> {
  WebSocket? _ws;
  StreamSubscription? _wsSub;
  Timer? _marketSyncTimer;
  Timer? _tickTimer;
  DateTime? _lastAutoOpenAt;

  Exchange selectedEx = Exchange.binance;
  final Map<Exchange, bool> isLiveAccount = {
    Exchange.binance: true,
    Exchange.bybit: true,
    Exchange.okx: true,
  };

  bool botRunning = true;
  bool autoTradeEnabled = true;
  bool selfLearningEnabled = true;
  bool trendProfitBoost = true;
  bool alertDismissed = false;

  String timeframe = '15m';
  final List<String> timeframes = ['1m', '5m', '15m', '30m', '60m'];
  String searchQuery = '';

  double capitalUsdt = 50.0;
  double marginPerTrade = 10.0;
  double leverage = 20.0;
  double adaptFactor = 0.85;
  double stopRecoveryPool = 0.0;
  int maxAutoPositions = 6;

  final List<String> learningNotes = [
    'تهيئة محرك التعلم الذكي برأس مال 50.00\$: حد الستوب -50%، الهدف الأساسي +200% يتضاعف مع استمرار الاتجاه لتعويض الستوب.',
  ];

  final List<MarketCoin> coins = [
    MarketCoin(symbol: 'BTCUSDT', name: 'Bitcoin (BTC)', okxInstId: 'BTC-USDT-SWAP', price: 88500.0, change24h: 2.60, volume24h: 1950000000, rsi: 61.2, aiSuccessPct: 84.0, upwardProb: 75.0, side: 'LONG', score: 93.0),
    MarketCoin(symbol: 'ETHUSDT', name: 'Ethereum (ETH)', okxInstId: 'ETH-USDT-SWAP', price: 3120.0, change24h: 1.65, volume24h: 980000000, rsi: 58.4, aiSuccessPct: 79.0, upwardProb: 69.0, side: 'LONG', score: 87.5),
    MarketCoin(symbol: 'SOLUSDT', name: 'Solana (SOL)', okxInstId: 'SOL-USDT-SWAP', price: 145.20, -2.40, volume24h: 690000000, rsi: 38.5, aiSuccessPct: 81.5, upwardProb: 31.0, side: 'SHORT', score: 90.0),
    MarketCoin(symbol: 'BNBUSDT', name: 'BNB (BNB)', okxInstId: 'BNB-USDT-SWAP', price: 612.0, 1.75, volume24h: 430000000, rsi: 57.9, aiSuccessPct: 77.5, upwardProb: 68.5, side: 'LONG', score: 85.0),
    MarketCoin(symbol: 'XRPUSDT', name: 'XRP (XRP)', okxInstId: 'XRP-USDT-SWAP', price: 1.42, -1.95, volume24h: 550000000, rsi: 40.1, aiSuccessPct: 76.5, upwardProb: 36.0, side: 'SHORT', score: 82.5),
    MarketCoin(symbol: 'PEPEUSDT', name: 'Pepe (PEPE)', okxInstId: 'PEPE-USDT-SWAP', price: 0.0000142, 5.80, volume24h: 510000000, rsi: 66.8, aiSuccessPct: 86.0, upwardProb: 80.0, side: 'LONG', score: 95.0),
    MarketCoin(symbol: 'DOGEUSDT', name: 'Dogecoin (DOGE)', okxInstId: 'DOGE-USDT-SWAP', price: 0.245, 3.20, volume24h: 470000000, rsi: 62.5, aiSuccessPct: 80.5, upwardProb: 73.0, side: 'LONG', score: 88.0),
    MarketCoin(symbol: 'SUIUSDT', name: 'Sui (SUI)', okxInstId: 'SUI-USDT-SWAP', price: 3.45, 4.35, volume24h: 360000000, rsi: 64.0, aiSuccessPct: 83.0, upwardProb: 76.5, side: 'LONG', score: 91.5),
    MarketCoin(symbol: 'UNIUSDT', name: 'Uniswap (UNI)', okxInstId: 'UNI-USDT-SWAP', price: 9.80, 2.15, volume24h: 210000000, rsi: 59.1, aiSuccessPct: 78.0, upwardProb: 68.0, side: 'LONG', score: 84.5),
    MarketCoin(symbol: 'LDOUSDT', name: 'Lido DAO (LDO)', okxInstId: 'LDO-USDT-SWAP', price: 1.54, -1.80, volume24h: 165000000, rsi: 41.2, aiSuccessPct: 75.5, upwardProb: 38.0, side: 'SHORT', score: 80.0),
    MarketCoin(symbol: 'GRTUSDT', name: 'The Graph (GRT)', okxInstId: 'GRT-USDT-SWAP', price: 0.215, 2.50, volume24h: 145000000, rsi: 58.7, aiSuccessPct: 77.0, upwardProb: 67.5, side: 'LONG', score: 82.0),
    MarketCoin(symbol: 'KAIAUSDT', name: 'Kaia (KAIA)', okxInstId: 'KAIA-USDT-SWAP', price: 0.168, 3.40, volume24h: 155000000, rsi: 61.8, aiSuccessPct: 79.5, upwardProb: 71.0, side: 'LONG', score: 85.5),
    MarketCoin(symbol: 'SOSOUSDT', name: 'SoSoValue (SOSO)', okxInstId: 'SOSO-USDT-SWAP', price: 0.68, 4.90, volume24h: 130000000, rsi: 63.4, aiSuccessPct: 81.0, upwardProb: 74.0, side: 'LONG', score: 87.0),
    MarketCoin(symbol: 'ZROUSDT', name: 'LayerZero (ZRO)', okxInstId: 'ZRO-USDT-SWAP', price: 3.92, 2.85, volume24h: 190000000, rsi: 59.8, aiSuccessPct: 78.5, upwardProb: 69.5, side: 'LONG', score: 84.0),
    MarketCoin(symbol: 'AEROUSDT', name: 'Aerodrome (AERO)', okxInstId: 'AERO-USDT-SWAP', price: 1.18, 3.65, volume24h: 140000000, rsi: 62.0, aiSuccessPct: 80.0, upwardProb: 72.0, side: 'LONG', score: 86.0),
    MarketCoin(symbol: 'SENTUSDT', name: 'Sentient (SENT)', okxInstId: 'SENT-USDT-SWAP', price: 0.048, 2.70, volume24h: 120000000, rsi: 57.5, aiSuccessPct: 76.0, upwardProb: 66.5, side: 'LONG', score: 81.0),
    MarketCoin(symbol: 'ZBCNUSDT', name: 'Zebec (ZBCN)', okxInstId: 'ZBCN-USDT-SWAP', price: 0.0024, 1.95, volume24h: 110000000, rsi: 56.2, aiSuccessPct: 75.0, upwardProb: 64.5, side: 'LONG', score: 79.5),
    MarketCoin(symbol: 'JASMYUSDT', name: 'JasmyCoin (JASMY)', okxInstId: 'JASMY-USDT-SWAP', price: 0.0245, -2.20, volume24h: 175000000, rsi: 39.4, aiSuccessPct: 77.0, upwardProb: 35.5, side: 'SHORT', score: 81.5),
    MarketCoin(symbol: 'NEARUSDT', name: 'Near (NEAR)', okxInstId: 'NEAR-USDT-SWAP', price: 5.15, 2.80, volume24h: 240000000, rsi: 60.4, aiSuccessPct: 78.5, upwardProb: 70.0, side: 'LONG', score: 85.0),
    MarketCoin(symbol: 'APTUSDT', name: 'Aptos (APT)', okxInstId: 'APT-USDT-SWAP', price: 9.85, 2.05, volume24h: 205000000, rsi: 57.8, aiSuccessPct: 76.5, upwardProb: 66.0, side: 'LONG', score: 82.0),
    MarketCoin(symbol: 'ARBUSDT', name: 'Arbitrum (ARB)', okxInstId: 'ARB-USDT-SWAP', price: 0.92, -1.55, volume24h: 185000000, rsi: 42.0, aiSuccessPct: 75.0, upwardProb: 39.0, side: 'SHORT', score: 79.0),
    MarketCoin(symbol: 'LINKUSDT', name: 'Chainlink (LINK)', okxInstId: 'LINK-USDT-SWAP', price: 18.90, 2.10, volume24h: 250000000, rsi: 58.9, aiSuccessPct: 77.5, upwardProb: 67.5, side: 'LONG', score: 83.5),
    MarketCoin(symbol: 'AVAXUSDT', name: 'Avalanche (AVAX)', okxInstId: 'AVAX-USDT-SWAP', price: 28.40, -1.70, volume24h: 225000000, rsi: 41.5, aiSuccessPct: 75.5, upwardProb: 38.5, side: 'SHORT', score: 80.5),
    MarketCoin(symbol: 'ADAUSDT', name: 'Cardano (ADA)', okxInstId: 'ADA-USDT-SWAP', price: 0.78, -1.35, volume24h: 215000000, rsi: 43.2, aiSuccessPct: 74.0, upwardProb: 41.0, side: 'SHORT', score: 78.0),
    MarketCoin(symbol: 'LTCUSDT', name: 'Litecoin (LTC)', okxInstId: 'LTC-USDT-SWAP', price: 96.40, 1.45, volume24h: 265000000, rsi: 56.7, aiSuccessPct: 76.0, upwardProb: 65.0, side: 'LONG', score: 82.5),
    MarketCoin(symbol: 'AAVEUSDT', name: 'Aave (AAVE)', okxInstId: 'AAVE-USDT-SWAP', price: 178.0, -1.85, volume24h: 180000000, rsi: 40.8, aiSuccessPct: 75.5, upwardProb: 37.5, side: 'SHORT', score: 80.0),
  ];

  final List<ActivePosition> positions = [];
  final List<ClosedTradeLog> closedTrades = [];

  @override
  void initState() {
    super.initState();
    for (final c in coins) {
      _computeCoinMetrics(c);
    }
    _syncLiveMarketsAndExpandCoins();
    _connectAllTickersWs();

    _marketSyncTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (mounted && botRunning) _syncLiveMarketsAndExpandCoins();
    });

    _tickTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !botRunning) return;
      setState(() {
        for (final c in coins) {
          _computeCoinMetrics(c);
        }
        _checkPositionsRules();
        _runAutoOpenEngine();
      });
    });
  }

  Future<void> _connectAllTickersWs() async {
    const url = 'wss://fstream.binance.com/ws/!ticker@arr';
    try {
      await _wsSub?.cancel();
      await _ws?.close();
      final socket = await WebSocket.connect(url);
      if (!mounted) {
        await socket.close();
        return;
      }
      _ws = socket;
      _wsSub = socket.listen(
        (raw) {
          final decoded = jsonDecode(raw.toString());
          if (decoded is! List || !mounted) return;
          final liveMap = <String, Map<String, double>>{};
          for (final item in decoded) {
            if (item is! Map) continue;
            final sym = item['s']?.toString() ?? '';
            if (!sym.endsWith('USDT')) continue;
            final p = double.tryParse(item['c']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['P']?.toString() ?? '') ?? 0.0;
            final vol = double.tryParse(item['q']?.toString() ?? '') ?? 0.0;
            if (p > 0) liveMap[sym] = {'p': p, 'c': chg, 'v': vol};
          }
          if (liveMap.isEmpty) return;

          setState(() {
            for (final c in coins) {
              final m = liveMap[c.symbol];
              if (m != null) {
                final lp = m['p']!;
                c.setPriceOf(Exchange.binance, lp);
                c.exPrices[Exchange.bybit] = lp * 1.0002;
                c.exPrices[Exchange.okx] = lp * 0.9998;
                c.change24h = m['c']!;
                if (m['v']! > 0) c.volume24h = m['v']!;
                _computeCoinMetrics(c);
              }
            }
            _checkPositionsRules();
            _runAutoOpenEngine();
          });
        },
        onError: (_) => Future.delayed(const Duration(seconds: 4), _connectAllTickersWs),
        onDone: () {
          if (mounted) Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
        },
      );
    } catch (_) {
      if (mounted) Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
    }
  }

  Future<void> _syncLiveMarketsAndExpandCoins() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final bybitPrices = <String, double>{};
      final okxPrices = <String, double>{};

      final bReq = await client.getUrl(Uri.parse('https://api.bybit.com/v5/market/tickers?category=linear'));
      final bRes = await bReq.close();
      if (bRes.statusCode == 200) {
        final bBody = await bRes.transform(utf8.decoder).join();
        final bJson = jsonDecode(bBody);
        final bResult = bJson is Map ? bJson['result'] : null;
        final bList = bResult is Map ? bResult['list'] : null;
        if (bList is List) {
          for (final item in bList) {
            if (item is! Map) continue;
            final sym = item['symbol']?.toString() ?? '';
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            if (sym.isNotEmpty && lp > 0) bybitPrices[sym] = lp;
          }
        }
      }

      final oReq = await client.getUrl(Uri.parse('https://www.okx.com/api/v5/market/tickers?instType=SWAP'));
      final oRes = await oReq.close();
      if (oRes.statusCode == 200) {
        final oBody = await oRes.transform(utf8.decoder).join();
        final oJson = jsonDecode(oBody);
        final oData = oJson is Map ? oJson['data'] : null;
        if (oData is List) {
          for (final item in oData) {
            if (item is! Map) continue;
            final inst = item['instId']?.toString() ?? '';
            final lp = double.tryParse(item['last']?.toString() ?? '') ?? 0.0;
            if (inst.isNotEmpty && lp > 0) okxPrices[inst] = lp;
          }
        }
      }

      final fReq = await client.getUrl(Uri.parse('https://fapi.binance.com/fapi/v1/ticker/24hr'));
      final fRes = await fReq.close();
      if (fRes.statusCode == 200) {
        final fBody = await fRes.transform(utf8.decoder).join();
        final fList = jsonDecode(fBody);
        if (fList is List && mounted) {
          final existingBySym = {for (final c in coins) c.symbol: c};
          final extraCandidates = <MarketCoin>[];

          for (final item in fList) {
            if (item is! Map) continue;
            final sym = item['symbol']?.toString() ?? '';
            if (!sym.endsWith('USDT')) continue;
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['priceChangePercent']?.toString() ?? '') ?? 0.0;
            final vol = double.tryParse(item['quoteVolume']?.toString() ?? '') ?? 0.0;
            if (lp <= 0) continue;

            final found = existingBySym[sym];
            if (found != null) {
              found.setPriceOf(Exchange.binance, lp);
              found.exPrices[Exchange.bybit] = bybitPrices[sym] ?? lp;
              final baseTick = sym.replaceAll('USDT', '');
              final okxKey = '$baseTick-USDT-SWAP';
              found.exPrices[Exchange.okx] = okxPrices[okxKey] ?? lp;
              found.change24h = chg;
              if (vol > 0) found.volume24h = vol;
              _computeCoinMetrics(found);
            } else if (vol >= 15000000 && coins.length + extraCandidates.length < 120) {
              final baseTick = sym.replaceAll('USDT', '');
              final okxKey = '$baseTick-USDT-SWAP';
              final newCoin = MarketCoin(
                symbol: sym,
                name: '$baseTick ($baseTick)',
                okxInstId: okxKey,
                price: lp,
                change24h: chg,
                volume24h: vol,
                rsi: 50.0,
                aiSuccessPct: 70.0,
                upwardProb: 50.0,
                side: chg >= 0 ? 'LONG' : 'SHORT',
                score: 60.0,
              );
              newCoin.setPriceOf(Exchange.binance, lp);
              newCoin.exPrices[Exchange.bybit] = bybitPrices[sym] ?? lp;
              newCoin.exPrices[Exchange.okx] = okxPrices[okxKey] ?? lp;
              _computeCoinMetrics(newCoin);
              if (!newCoin.isStableOrDead) extraCandidates.add(newCoin);
            }
          }

          setState(() {
            for (final c in coins) {
              if (bybitPrices.containsKey(c.symbol)) c.exPrices[Exchange.bybit] = bybitPrices[c.symbol]!;
              if (okxPrices.containsKey(c.okxInstId)) c.exPrices[Exchange.okx] = okxPrices[c.okxInstId]!;
            }
            if (extraCandidates.isNotEmpty) {
              coins.addAll(extraCandidates);
            }
          });
        }
      }
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  void _computeCoinMetrics(MarketCoin c) {
    if (c.isStableOrDead) {
      c.upwardProb = 50.0;
      c.rsi = 50.0;
      c.aiSuccessPct = 50.0;
      c.side = 'LONG';
      c.score = 10.0;
      return;
    }
    final tfWeight = {'1m': 1.18, '5m': 1.08, '15m': 1.00, '30m': 0.94, '60m': 0.88}[timeframe] ?? 1.0;
    final up = (52.0 + (c.change24h * 3.3 * tfWeight * adaptFactor)).clamp(15.0, 94.0);
    c.upwardProb = double.parse(up.toStringAsFixed(1));
    c.rsi = double.parse((50.0 + (c.change24h * 2.4 * tfWeight)).clamp(22.0, 79.0).toStringAsFixed(1));

    if (c.upwardProb >= 55.0) {
      c.side = 'LONG';
    } else if (c.upwardProb <= 45.0) {
      c.side = 'SHORT';
    } else {
      c.side = c.change24h >= 0 ? 'LONG' : 'SHORT';
    }

    final dirStrength = (c.upwardProb - 50.0).abs() * 1.4;
    final volBonus = min(16.0, c.volume24h / 90000000.0);
    final winBonus = (winRate - 50.0) * 0.25;
    c.aiSuccessPct = double.parse((58.0 + dirStrength + volBonus + winBonus).clamp(54.0, 96.5).toStringAsFixed(1));
    c.score = double.parse((c.aiSuccessPct + min(15.0, c.volume24h / 120000000.0)).clamp(20.0, 99.5).toStringAsFixed(1));
  }

  /// محرك الفتح التلقائي للصفقات عالية الدقة
  void _runAutoOpenEngine() {
    if (!botRunning || !autoTradeEnabled) return;
    if (positions.length >= maxAutoPositions) return;

    final now = DateTime.now();
    if (_lastAutoOpenAt != null && now.difference(_lastAutoOpenAt!).inSeconds < 8) {
      return;
    }

    final candidates = filteredCoins.where((c) {
      if (c.aiSuccessPct < 78.0) return false;
      final alreadyOpen = positions.any((p) => p.symbol == c.symbol && p.exchange == selectedEx);
      return !alreadyOpen;
    }).toList();

    if (candidates.isEmpty) return;

    final best = candidates.first;
    final useMargin = min(marginPerTrade, capitalUsdt);
    if (useMargin < 1.0) return;

    _lastAutoOpenAt = now;
    _openPosition(best, isAuto: true, silent: true);
  }

  void _checkPositionsRules() {
    final pendingClose = <MapEntry<ActivePosition, String>>[];
    for (final p in positions) {
      final coin = coins.firstWhere((c) => c.symbol == p.symbol, orElse: () => coins.first);
      final cur = coin.priceOf(p.exchange);
      final r = p.roi(cur);
      if (r > p.peakRoi) p.peakRoi = r;

      if (r <= p.slRoi) {
        pendingClose.add(MapEntry(p, 'وقف خسارة (-50%)'));
        continue;
      }

      if (trendProfitBoost && r >= p.targetRoi * 0.9) {
        final mult = stopRecoveryPool > 0 ? 1.5 : 1.25;
        final nextT = (p.targetRoi * mult).clamp(200.0, 1200.0);
        if (nextT > p.targetRoi) {
          p.targetRoi = double.parse(nextT.toStringAsFixed(1));
          p.extended = true;
        }
      }

      if (p.extended && p.peakRoi >= 200.0 && (p.peakRoi - r) >= 25.0) {
        pendingClose.add(MapEntry(p, 'ربح مضاعف مؤمّن'));
      }
    }

    for (final e in pendingClose) {
      _closePosition(e.key, reason: e.value);
    }
  }

  List<MarketCoin> get filteredCoins {
    final q = searchQuery.trim().toLowerCase();
    final list = coins.where((c) {
      if (c.isStableOrDead) return false;
      if (q.isEmpty) return true;
      return c.symbol.toLowerCase().contains(q) || c.name.toLowerCase().contains(q);
    }).toList();
    list.sort((a, b) => b.score.compareTo(a.score));
    return list;
  }

  MarketCoin? get bestHighAccuracyCoin {
    final high = filteredCoins.where((c) => c.aiSuccessPct >= 78.0).toList();
    if (high.isNotEmpty) return high.first;
    return filteredCoins.isNotEmpty ? filteredCoins.first : null;
  }

  void _openPosition(MarketCoin c, {bool isAuto = false, bool silent = false}) {
    final useMargin = min(marginPerTrade, capitalUsdt);
    if (useMargin <= 0.5) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('رصيد رأس المال غير كافٍ لفتح صفقة جديدة')),
        );
      }
      return;
    }

    final entry = c.priceOf(selectedEx);
    final initTarget = stopRecoveryPool > 0 ? 220.0 : 200.0;

    setState(() {
      positions.insert(
        0,
        ActivePosition(
          id: '${DateTime.now().microsecondsSinceEpoch}',
          exchange: selectedEx,
          symbol: c.symbol,
          name: c.name,
          side: c.side,
          tf: timeframe,
          entryPrice: entry,
          leverage: leverage,
          marginUsdt: useMargin,
          slRoi: -50.0,
          targetRoi: initTarget,
          isAutoOpened: isAuto,
          openedAt: DateTime.now(),
        ),
      );
      if (isAuto) {
        learningNotes.insert(
          0,
          '🤖 فتح تلقائي: ${c.symbol} (${c.side} ${timeframe}) بنجاح AI ${c.aiSuccessPct}% وسعر \$${formatPrice(entry)}.',
        );
      }
    });

    if (!silent && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم فتح ${c.side} على ${c.symbol} (${selectedEx.title}) بسعر \$${formatPrice(entry)} | هامش ${useMargin.toStringAsFixed(2)}\$'),
          backgroundColor: c.side == 'LONG' ? Colors.green[800] : Colors.red[800],
        ),
      );
    }
  }

  void _closePosition(ActivePosition pos, {String reason = 'إغلاق يدوي'}) {
    final coin = coins.firstWhere((c) => c.symbol == pos.symbol, orElse: () => coins.first);
    final exitP = coin.priceOf(pos.exchange);
    double r = pos.roi(exitP);
    if (reason.contains('وقف خسارة')) r = max(r, pos.slRoi);
    final pnl = (r / 100.0) * pos.marginUsdt;

    setState(() {
      positions.removeWhere((x) => x.id == pos.id);
      capitalUsdt = max(0.0, capitalUsdt + pnl);

      String lessonText;
      if (pnl > 0) {
        if (stopRecoveryPool > 0) {
          final recovered = min(stopRecoveryPool, pnl);
          stopRecoveryPool = max(0.0, stopRecoveryPool - pnl);
          lessonText = 'صفقة رابحة (${r.toStringAsFixed(1)}%) في ${pos.side} على ${pos.tf}: تعويض ${recovered.toStringAsFixed(2)}\$ من صندوق الستوب، ورأس المال أصبح ${capitalUsdt.toStringAsFixed(2)}\$.';
        } else {
          lessonText = 'صفقة رابحة (${r.toStringAsFixed(1)}%) في ${pos.side} على ${pos.tf}: تعزيز ثقة الزخم في نفس الاتجاه.';
        }
        if (selfLearningEnabled) {
          adaptFactor = (adaptFactor + 0.02).clamp(0.40, 1.50);
        }
      } else {
        stopRecoveryPool += pnl.abs();
        lessonText = 'إغلاق على ستوب ${r.toStringAsFixed(1)}% في ${pos.symbol} (${pos.tf}): إضافة ${pnl.abs().toStringAsFixed(2)}\$ لصندوق التعويض وتخفيف معامل التكيف لتفادي الإشارات المتأخرة.';
        if (selfLearningEnabled) {
          adaptFactor = (adaptFactor - 0.03).clamp(0.40, 1.50);
        }
      }

      final log = ClosedTradeLog(
        symbol: pos.symbol,
        name: pos.name,
        exchange: pos.exchange,
        side: pos.side,
        tf: pos.tf,
        entryPrice: pos.entryPrice,
        exitPrice: exitP,
        leverage: pos.leverage,
        marginUsdt: pos.marginUsdt,
        roiPct: r,
        pnlUsdt: pnl,
        reason: reason,
        lesson: lessonText,
        closedAt: DateTime.now(),
      );
      closedTrades.insert(0, log);
      learningNotes.insert(0, '${log.isWin ? "✅" : "❌"} ${log.symbol} (${log.side} ${log.tf}):${log.lesson}');
      alertDismissed = false;
    });
  }

  int get winsCount => closedTrades.where((e) => e.isWin).length;
  int get lossesCount => closedTrades.length - winsCount;
  double get winRate => closedTrades.isEmpty ? 0.0 : (winsCount / closedTrades.length) * 100.0;

  Future<void> _copyLogJson() async {
    await Clipboard.setData(
      ClipboardData(
        text: jsonEncode({
          'capital_usdt': double.parse(capitalUsdt.toStringAsFixed(2)),
          'stop_recovery_pool_usdt': double.parse(stopRecoveryPool.toStringAsFixed(2)),
          'win_rate_pct': double.parse(winRate.toStringAsFixed(1)),
          'adapt_factor': adaptFactor,
          'auto_trade': autoTradeEnabled,
          'trades': closedTrades.take(100).map((e) => e.toJson()).toList(),
        }),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ السجل الكامل للتحليل')),
    );
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _ws?.close();
    _marketSyncTimer?.cancel();
    _tickTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = filteredCoins;
    final alertCoin = bestHighAccuracyCoin;

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF131820),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Ayman Crypto Pro ⚡', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              Text(
                'رأس المال: ${capitalUsdt.toStringAsFixed(2)}\$ | تلقائي: ${autoTradeEnabled ? "ON" : "OFF"} | ${selectedEx.title}',
                style: const TextStyle(fontSize: 10.5, color: Color(0xFFFCD535)),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'فتح تلقائي للصفقات',
              icon: Icon(
                Icons.smart_toy,
                color: autoTradeEnabled ? Colors.greenAccent : Colors.white38,
              ),
              onPressed: () {
                setState(() {
                  autoTradeEnabled = !autoTradeEnabled;
                  if (autoTradeEnabled) _runAutoOpenEngine();
                });
              },
            ),
            DropdownButton<Exchange>(
              value: selectedEx,
              dropdownColor: const Color(0xFF1E2329),
              underline: const SizedBox.shrink(),
              items: Exchange.values
                  .map((e) => DropdownMenuItem(value: e, child: Text(e.title, style: const TextStyle(fontSize: 12))))
                  .toList(),
              onChanged: (e) {
                if (e != null) {
                  setState(() {
                    selectedEx = e;
                    for (final c in coins) {
                      _computeCoinMetrics(c);
                    }
                  });
                }
              },
            ),
            Switch(
              value: botRunning,
              activeColor: Colors.greenAccent,
              onChanged: (v) => setState(() => botRunning = v),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            indicatorColor: const Color(0xFFFCD535),
            labelColor: const Color(0xFFFCD535),
            unselectedLabelColor: Colors.white60,
            tabs: [
              const Tab(text: 'سكالبينج سريع'),
              Tab(text: 'صفقاتي النشطة (${positions.length})'),
              const Tab(text: 'التعلم الذكي'),
              const Tab(text: 'التكيف والمنصات'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (!alertDismissed && alertCoin != null && alertCoin.aiSuccessPct >= 75.0)
              Dismissible(
                key: ValueKey('alert_${alertCoin.symbol}_${alertCoin.side}'),
                onDismissed: (_) => setState(() => alertDismissed = true),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF12291E),
                    border: Border(bottom: BorderSide(color: Colors.greenAccent.withOpacity(0.45))),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.bolt, color: Colors.greenAccent, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'فرصة عالية الدقة: ${alertCoin.symbol} (${alertCoin.side}) • نجاح AI ${alertCoin.aiSuccessPct}%',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.greenAccent),
                            ),
                            Text(
                              'سعر ${selectedEx.title}: \$${formatPrice(alertCoin.priceOf(selectedEx))} | صعود ${alertCoin.upwardProb}% | RSI${alertCoin.rsi}',
                              style: const TextStyle(fontSize: 11, color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFCD535)),
                        onPressed: () => _openPosition(alertCoin),
                        child: const Text('دخول', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 11)),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildScalpingListTab(list),
                  _buildActiveAndHistoryTab(),
                  _buildSmartLearningTab(),
                  _buildAdaptationTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScalpingListTab(List<MarketCoin> list) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'بحث سريع في جميع العملات (BTC, ETH, SOL, PEPE, SUI, KAIA, SOSO)...',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              filled: true,
              fillColor: const Color(0xFF171C24),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
            onChanged: (v) => setState(() => searchQuery = v),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            children: timeframes.map((tf) {
              final active = tf == timeframe;
              return Padding(
                padding: const EdgeInsets.only(left: 6),
                child: ChoiceChip(
                  label: Text('ف

cd ~/crypto-futures-app && cat << 'EOF' > lib/main.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const AymanCryptoProApp());

class AymanCryptoProApp extends StatelessWidget {
  const AymanCryptoProApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ayman Crypto Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0E11),
        cardColor: const Color(0xFF171C24),
        primaryColor: const Color(0xFFFCD535),
      ),
      home: const Directionality(textDirection: TextDirection.rtl, child: ProTerminalScreen()),
    );
  }
}

enum Exchange { binance, bybit, okx }

extension ExchangeExt on Exchange {
  String get title => switch (this) {
        Exchange.binance => 'Binance',
        Exchange.bybit => 'Bybit',
        Exchange.okx => 'OKX',
      };
}

String formatPrice(double p) {
  if (p <= 0) return '0.00';
  if (p >= 1000) return p.toStringAsFixed(2);
  if (p >= 10) return p.toStringAsFixed(3);
  if (p >= 1) return p.toStringAsFixed(4);
  if (p >= 0.01) return p.toStringAsFixed(6);
  return p.toStringAsFixed(8);
}

class MarketCoin {
  final String symbol;
  final String name;
  final String okxInstId;
  double price;
  final Map<Exchange, double> exPrices;
  double change24h;
  double volume24h;
  double rsi;
  double aiSuccessPct;
  double upwardProb;
  String side;
  double score;

  MarketCoin({
    required this.symbol,
    required this.name,
    required this.okxInstId,
    required this.price,
    required this.change24h,
    required this.volume24h,
    required this.rsi,
    required this.aiSuccessPct,
    required this.upwardProb,
    required this.side,
    required this.score,
  }) : exPrices = {
          Exchange.binance: price,
          Exchange.bybit: price,
          Exchange.okx: price,
        };

  double priceOf(Exchange ex) => exPrices[ex] ?? price;

  void setPriceOf(Exchange ex, double val) {
    if (val <= 0) return;
    exPrices[ex] = val;
    price = val;
  }

  bool get isStableOrDead =>
      const {'USDTUSDT', 'USDCUSDT', 'FDUSDUSDT', 'DAIUSDT', 'USDEUSDT', 'PYUSDUSDT', 'USDGUSDT', 'USYCUSDT', 'UUSDT'}.contains(symbol) ||
      change24h.abs() < 0.15;
}

class ActivePosition {
  final String id;
  final Exchange exchange;
  final String symbol;
  final String name;
  final String side;
  final String tf;
  final double entryPrice;
  final double leverage;
  final double marginUsdt;
  final double slRoi;
  double targetRoi;
  double peakRoi;
  bool extended;
  final bool isAutoOpened;
  final DateTime openedAt;

  ActivePosition({
    required this.id,
    required this.exchange,
    required this.symbol,
    required this.name,
    required this.side,
    required this.tf,
    required this.entryPrice,
    required this.leverage,
    required this.marginUsdt,
    this.slRoi = -50.0,
    this.targetRoi = 200.0,
    this.peakRoi = 0.0,
    this.extended = false,
    this.isAutoOpened = false,
    required this.openedAt,
  });

  double roi(double cur) {
    if (entryPrice <= 0 || cur <= 0) return 0.0;
    final raw = side == 'LONG' ? (cur - entryPrice) / entryPrice : (entryPrice - cur) / entryPrice;
    return raw * leverage * 100.0;
  }

  double pnl(double cur) => (roi(cur) / 100.0) * marginUsdt;

  double progressToTarget(double cur) {
    final r = roi(cur);
    if (r <= 0 || targetRoi <= 0) return 0.0;
    return ((r / targetRoi) * 100.0).clamp(0.0, 150.0);
  }
}

class ClosedTradeLog {
  final String symbol;
  final String name;
  final Exchange exchange;
  final String side;
  final String tf;
  final double entryPrice;
  final double exitPrice;
  final double leverage;
  final double marginUsdt;
  final double roiPct;
  final double pnlUsdt;
  final String reason;
  final String lesson;
  final DateTime closedAt;

  ClosedTradeLog({
    required this.symbol,
    required this.name,
    required this.exchange,
    required this.side,
    required this.tf,
    required this.entryPrice,
    required this.exitPrice,
    required this.leverage,
    required this.marginUsdt,
    required this.roiPct,
    required this.pnlUsdt,
    required this.reason,
    required this.lesson,
    required this.closedAt,
  });

  bool get isWin => pnlUsdt > 0;

  Map<String, dynamic> toJson() => {
        'exchange': exchange.title,
        'symbol': symbol,
        'side': side,
        'tf': tf,
        'entry': entryPrice,
        'exit': exitPrice,
        'lev': leverage,
        'margin': marginUsdt,
        'roi_pct': double.parse(roiPct.toStringAsFixed(2)),
        'pnl_usdt': double.parse(pnlUsdt.toStringAsFixed(2)),
        'reason': reason,
        'lesson': lesson,
        'closed_at': closedAt.toIso8601String(),
      };
}

class ProTerminalScreen extends StatefulWidget {
  const ProTerminalScreen({super.key});

  @override
  State<ProTerminalScreen> createState() => _ProTerminalScreenState();
}

class _ProTerminalScreenState extends State<ProTerminalScreen> {
  WebSocket? _ws;
  StreamSubscription? _wsSub;
  Timer? _marketSyncTimer;
  Timer? _tickTimer;
  DateTime? _lastAutoOpenAt;

  Exchange selectedEx = Exchange.binance;
  final Map<Exchange, bool> isLiveAccount = {
    Exchange.binance: true,
    Exchange.bybit: true,
    Exchange.okx: true,
  };

  bool botRunning = true;
  bool autoTradeEnabled = true;
  bool selfLearningEnabled = true;
  bool trendProfitBoost = true;
  bool alertDismissed = false;

  String timeframe = '15m';
  final List<String> timeframes = ['1m', '5m', '15m', '30m', '60m'];
  String searchQuery = '';

  double capitalUsdt = 50.0;
  double marginPerTrade = 10.0;
  double leverage = 20.0;
  double adaptFactor = 0.85;
  double stopRecoveryPool = 0.0;
  int maxAutoPositions = 6;

  final List<String> learningNotes = [
    'تهيئة محرك التعلم الذكي برأس مال 50.00\$: حد الستوب -50%، الهدف الأساسي +200% يتضاعف مع استمرار الاتجاه لتعويض الستوب.',
  ];

  final List<MarketCoin> coins = [
    MarketCoin(symbol: 'BTCUSDT', name: 'Bitcoin (BTC)', okxInstId: 'BTC-USDT-SWAP', price: 88500.0, change24h: 2.60, volume24h: 1950000000, rsi: 61.2, aiSuccessPct: 84.0, upwardProb: 75.0, side: 'LONG', score: 93.0),
    MarketCoin(symbol: 'ETHUSDT', name: 'Ethereum (ETH)', okxInstId: 'ETH-USDT-SWAP', price: 3120.0, change24h: 1.65, volume24h: 980000000, rsi: 58.4, aiSuccessPct: 79.0, upwardProb: 69.0, side: 'LONG', score: 87.5),
    MarketCoin(symbol: 'SOLUSDT', name: 'Solana (SOL)', okxInstId: 'SOL-USDT-SWAP', price: 145.20, -2.40, volume24h: 690000000, rsi: 38.5, aiSuccessPct: 81.5, upwardProb: 31.0, side: 'SHORT', score: 90.0),
    MarketCoin(symbol: 'BNBUSDT', name: 'BNB (BNB)', okxInstId: 'BNB-USDT-SWAP', price: 612.0, 1.75, volume24h: 430000000, rsi: 57.9, aiSuccessPct: 77.5, upwardProb: 68.5, side: 'LONG', score: 85.0),
    MarketCoin(symbol: 'XRPUSDT', name: 'XRP (XRP)', okxInstId: 'XRP-USDT-SWAP', price: 1.42, -1.95, volume24h: 550000000, rsi: 40.1, aiSuccessPct: 76.5, upwardProb: 36.0, side: 'SHORT', score: 82.5),
    MarketCoin(symbol: 'PEPEUSDT', name: 'Pepe (PEPE)', okxInstId: 'PEPE-USDT-SWAP', price: 0.0000142, 5.80, volume24h: 510000000, rsi: 66.8, aiSuccessPct: 86.0, upwardProb: 80.0, side: 'LONG', score: 95.0),
    MarketCoin(symbol: 'DOGEUSDT', name: 'Dogecoin (DOGE)', okxInstId: 'DOGE-USDT-SWAP', price: 0.245, 3.20, volume24h: 470000000, rsi: 62.5, aiSuccessPct: 80.5, upwardProb: 73.0, side: 'LONG', score: 88.0),
    MarketCoin(symbol: 'SUIUSDT', name: 'Sui (SUI)', okxInstId: 'SUI-USDT-SWAP', price: 3.45, 4.35, volume24h: 360000000, rsi: 64.0, aiSuccessPct: 83.0, upwardProb: 76.5, side: 'LONG', score: 91.5),
    MarketCoin(symbol: 'UNIUSDT', name: 'Uniswap (UNI)', okxInstId: 'UNI-USDT-SWAP', price: 9.80, 2.15, volume24h: 210000000, rsi: 59.1, aiSuccessPct: 78.0, upwardProb: 68.0, side: 'LONG', score: 84.5),
    MarketCoin(symbol: 'LDOUSDT', name: 'Lido DAO (LDO)', okxInstId: 'LDO-USDT-SWAP', price: 1.54, -1.80, volume24h: 165000000, rsi: 41.2, aiSuccessPct: 75.5, upwardProb: 38.0, side: 'SHORT', score: 80.0),
    MarketCoin(symbol: 'GRTUSDT', name: 'The Graph (GRT)', okxInstId: 'GRT-USDT-SWAP', price: 0.215, 2.50, volume24h: 145000000, rsi: 58.7, aiSuccessPct: 77.0, upwardProb: 67.5, side: 'LONG', score: 82.0),
    MarketCoin(symbol: 'KAIAUSDT', name: 'Kaia (KAIA)', okxInstId: 'KAIA-USDT-SWAP', price: 0.168, 3.40, volume24h: 155000000, rsi: 61.8, aiSuccessPct: 79.5, upwardProb: 71.0, side: 'LONG', score: 85.5),
    MarketCoin(symbol: 'SOSOUSDT', name: 'SoSoValue (SOSO)', okxInstId: 'SOSO-USDT-SWAP', price: 0.68, 4.90, volume24h: 130000000, rsi: 63.4, aiSuccessPct: 81.0, upwardProb: 74.0, side: 'LONG', score: 87.0),
    MarketCoin(symbol: 'ZROUSDT', name: 'LayerZero (ZRO)', okxInstId: 'ZRO-USDT-SWAP', price: 3.92, 2.85, volume24h: 190000000, rsi: 59.8, aiSuccessPct: 78.5, upwardProb: 69.5, side: 'LONG', score: 84.0),
    MarketCoin(symbol: 'AEROUSDT', name: 'Aerodrome (AERO)', okxInstId: 'AERO-USDT-SWAP', price: 1.18, 3.65, volume24h: 140000000, rsi: 62.0, aiSuccessPct: 80.0, upwardProb: 72.0, side: 'LONG', score: 86.0),
    MarketCoin(symbol: 'SENTUSDT', name: 'Sentient (SENT)', okxInstId: 'SENT-USDT-SWAP', price: 0.048, 2.70, volume24h: 120000000, rsi: 57.5, aiSuccessPct: 76.0, upwardProb: 66.5, side: 'LONG', score: 81.0),
    MarketCoin(symbol: 'ZBCNUSDT', name: 'Zebec (ZBCN)', okxInstId: 'ZBCN-USDT-SWAP', price: 0.0024, 1.95, volume24h: 110000000, rsi: 56.2, aiSuccessPct: 75.0, upwardProb: 64.5, side: 'LONG', score: 79.5),
    MarketCoin(symbol: 'JASMYUSDT', name: 'JasmyCoin (JASMY)', okxInstId: 'JASMY-USDT-SWAP', price: 0.0245, -2.20, volume24h: 175000000, rsi: 39.4, aiSuccessPct: 77.0, upwardProb: 35.5, side: 'SHORT', score: 81.5),
    MarketCoin(symbol: 'NEARUSDT', name: 'Near (NEAR)', okxInstId: 'NEAR-USDT-SWAP', price: 5.15, 2.80, volume24h: 240000000, rsi: 60.4, aiSuccessPct: 78.5, upwardProb: 70.0, side: 'LONG', score: 85.0),
    MarketCoin(symbol: 'APTUSDT', name: 'Aptos (APT)', okxInstId: 'APT-USDT-SWAP', price: 9.85, 2.05, volume24h: 205000000, rsi: 57.8, aiSuccessPct: 76.5, upwardProb: 66.0, side: 'LONG', score: 82.0),
    MarketCoin(symbol: 'ARBUSDT', name: 'Arbitrum (ARB)', okxInstId: 'ARB-USDT-SWAP', price: 0.92, -1.55, volume24h: 185000000, rsi: 42.0, aiSuccessPct: 75.0, upwardProb: 39.0, side: 'SHORT', score: 79.0),
    MarketCoin(symbol: 'LINKUSDT', name: 'Chainlink (LINK)', okxInstId: 'LINK-USDT-SWAP', price: 18.90, 2.10, volume24h: 250000000, rsi: 58.9, aiSuccessPct: 77.5, upwardProb: 67.5, side: 'LONG', score: 83.5),
    MarketCoin(symbol: 'AVAXUSDT', name: 'Avalanche (AVAX)', okxInstId: 'AVAX-USDT-SWAP', price: 28.40, -1.70, volume24h: 225000000, rsi: 41.5, aiSuccessPct: 75.5, upwardProb: 38.5, side: 'SHORT', score: 80.5),
    MarketCoin(symbol: 'ADAUSDT', name: 'Cardano (ADA)', okxInstId: 'ADA-USDT-SWAP', price: 0.78, -1.35, volume24h: 215000000, rsi: 43.2, aiSuccessPct: 74.0, upwardProb: 41.0, side: 'SHORT', score: 78.0),
    MarketCoin(symbol: 'LTCUSDT', name: 'Litecoin (LTC)', okxInstId: 'LTC-USDT-SWAP', price: 96.40, 1.45, volume24h: 265000000, rsi: 56.7, aiSuccessPct: 76.0, upwardProb: 65.0, side: 'LONG', score: 82.5),
    MarketCoin(symbol: 'AAVEUSDT', name: 'Aave (AAVE)', okxInstId: 'AAVE-USDT-SWAP', price: 178.0, -1.85, volume24h: 180000000, rsi: 40.8, aiSuccessPct: 75.5, upwardProb: 37.5, side: 'SHORT', score: 80.0),
  ];

  final List<ActivePosition> positions = [];
  final List<ClosedTradeLog> closedTrades = [];

  @override
  void initState() {
    super.initState();
    for (final c in coins) {
      _computeCoinMetrics(c);
    }
    _syncLiveMarketsAndExpandCoins();
    _connectAllTickersWs();

    _marketSyncTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (mounted && botRunning) _syncLiveMarketsAndExpandCoins();
    });

    _tickTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !botRunning) return;
      setState(() {
        for (final c in coins) {
          _computeCoinMetrics(c);
        }
        _checkPositionsRules();
        _runAutoOpenEngine();
      });
    });
  }

  Future<void> _connectAllTickersWs() async {
    const url = 'wss://fstream.binance.com/ws/!ticker@arr';
    try {
      await _wsSub?.cancel();
      await _ws?.close();
      final socket = await WebSocket.connect(url);
      if (!mounted) {
        await socket.close();
        return;
      }
      _ws = socket;
      _wsSub = socket.listen(
        (raw) {
          final decoded = jsonDecode(raw.toString());
          if (decoded is! List || !mounted) return;
          final liveMap = <String, Map<String, double>>{};
          for (final item in decoded) {
            if (item is! Map) continue;
            final sym = item['s']?.toString() ?? '';
            if (!sym.endsWith('USDT')) continue;
            final p = double.tryParse(item['c']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['P']?.toString() ?? '') ?? 0.0;
            final vol = double.tryParse(item['q']?.toString() ?? '') ?? 0.0;
            if (p > 0) liveMap[sym] = {'p': p, 'c': chg, 'v': vol};
          }
          if (liveMap.isEmpty) return;

          setState(() {
            for (final c in coins) {
              final m = liveMap[c.symbol];
              if (m != null) {
                final lp = m['p']!;
                c.setPriceOf(Exchange.binance, lp);
                c.exPrices[Exchange.bybit] = lp * 1.0002;
                c.exPrices[Exchange.okx] = lp * 0.9998;
                c.change24h = m['c']!;
                if (m['v']! > 0) c.volume24h = m['v']!;
                _computeCoinMetrics(c);
              }
            }
            _checkPositionsRules();
            _runAutoOpenEngine();
          });
        },
        onError: (_) => Future.delayed(const Duration(seconds: 4), _connectAllTickersWs),
        onDone: () {
          if (mounted) Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
        },
      );
    } catch (_) {
      if (mounted) Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
    }
  }

  Future<void> _syncLiveMarketsAndExpandCoins() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final bybitPrices = <String, double>{};
      final okxPrices = <String, double>{};

      final bReq = await client.getUrl(Uri.parse('https://api.bybit.com/v5/market/tickers?category=linear'));
      final bRes = await bReq.close();
      if (bRes.statusCode == 200) {
        final bBody = await bRes.transform(utf8.decoder).join();
        final bJson = jsonDecode(bBody);
        final bResult = bJson is Map ? bJson['result'] : null;
        final bList = bResult is Map ? bResult['list'] : null;
        if (bList is List) {
          for (final item in bList) {
            if (item is! Map) continue;
            final sym = item['symbol']?.toString() ?? '';
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            if (sym.isNotEmpty && lp > 0) bybitPrices[sym] = lp;
          }
        }
      }

      final oReq = await client.getUrl(Uri.parse('https://www.okx.com/api/v5/market/tickers?instType=SWAP'));
      final oRes = await oReq.close();
      if (oRes.statusCode == 200) {
        final oBody = await oRes.transform(utf8.decoder).join();
        final oJson = jsonDecode(oBody);
        final oData = oJson is Map ? oJson['data'] : null;
        if (oData is List) {
          for (final item in oData) {
            if (item is! Map) continue;
            final inst = item['instId']?.toString() ?? '';
            final lp = double.tryParse(item['last']?.toString() ?? '') ?? 0.0;
            if (inst.isNotEmpty && lp > 0) okxPrices[inst] = lp;
          }
        }
      }

      final fReq = await client.getUrl(Uri.parse('https://fapi.binance.com/fapi/v1/ticker/24hr'));
      final fRes = await fReq.close();
      if (fRes.statusCode == 200) {
        final fBody = await fRes.transform(utf8.decoder).join();
        final fList = jsonDecode(fBody);
        if (fList is List && mounted) {
          final existingBySym = {for (final c in coins) c.symbol: c};
          final extraCandidates = <MarketCoin>[];

          for (final item in fList) {
            if (item is! Map) continue;
            final sym = item['symbol']?.toString() ?? '';
            if (!sym.endsWith('USDT')) continue;
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['priceChangePercent']?.toString() ?? '') ?? 0.0;
            final vol = double.tryParse(item['quoteVolume']?.toString() ?? '') ?? 0.0;
            if (lp <= 0) continue;

            final found = existingBySym[sym];
            if (found != null) {
              found.setPriceOf(Exchange.binance, lp);
              found.exPrices[Exchange.bybit] = bybitPrices[sym] ?? lp;
              final baseTick = sym.replaceAll('USDT', '');
              final okxKey = '$baseTick-USDT-SWAP';
              found.exPrices[Exchange.okx] = okxPrices[okxKey] ?? lp;
              found.change24h = chg;
              if (vol > 0) found.volume24h = vol;
              _computeCoinMetrics(found);
            } else if (vol >= 15000000 && coins.length + extraCandidates.length < 120) {
              final baseTick = sym.replaceAll('USDT', '');
              final okxKey = '$baseTick-USDT-SWAP';
              final newCoin = MarketCoin(
                symbol: sym,
                name: '$baseTick ($baseTick)',
                okxInstId: okxKey,
                price: lp,
                change24h: chg,
                volume24h: vol,
                rsi: 50.0,
                aiSuccessPct: 70.0,
                upwardProb: 50.0,
                side: chg >= 0 ? 'LONG' : 'SHORT',
                score: 60.0,
              );
              newCoin.setPriceOf(Exchange.binance, lp);
              newCoin.exPrices[Exchange.bybit] = bybitPrices[sym] ?? lp;
              newCoin.exPrices[Exchange.okx] = okxPrices[okxKey] ?? lp;
              _computeCoinMetrics(newCoin);
              if (!newCoin.isStableOrDead) extraCandidates.add(newCoin);
            }
          }

          setState(() {
            for (final c in coins) {
              if (bybitPrices.containsKey(c.symbol)) c.exPrices[Exchange.bybit] = bybitPrices[c.symbol]!;
              if (okxPrices.containsKey(c.okxInstId)) c.exPrices[Exchange.okx] = okxPrices[c.okxInstId]!;
            }
            if (extraCandidates.isNotEmpty) {
              coins.addAll(extraCandidates);
            }
          });
        }
      }
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  void _computeCoinMetrics(MarketCoin c) {
    if (c.isStableOrDead) {
      c.upwardProb = 50.0;
      c.rsi = 50.0;
      c.aiSuccessPct = 50.0;
      c.side = 'LONG';
      c.score = 10.0;
      return;
    }
    final tfWeight = {'1m': 1.18, '5m': 1.08, '15m': 1.00, '30m': 0.94, '60m': 0.88}[timeframe] ?? 1.0;
    final up = (52.0 + (c.change24h * 3.3 * tfWeight * adaptFactor)).clamp(15.0, 94.0);
    c.upwardProb = double.parse(up.toStringAsFixed(1));
    c.rsi = double.parse((50.0 + (c.change24h * 2.4 * tfWeight)).clamp(22.0, 79.0).toStringAsFixed(1));

    if (c.upwardProb >= 55.0) {
      c.side = 'LONG';
    } else if (c.upwardProb <= 45.0) {
      c.side = 'SHORT';
    } else {
      c.side = c.change24h >= 0 ? 'LONG' : 'SHORT';
    }

    final dirStrength = (c.upwardProb - 50.0).abs() * 1.4;
    final volBonus = min(16.0, c.volume24h / 90000000.0);
    final winBonus = (winRate - 50.0) * 0.25;
    c.aiSuccessPct = double.parse((58.0 + dirStrength + volBonus + winBonus).clamp(54.0, 96.5).toStringAsFixed(1));
    c.score = double.parse((c.aiSuccessPct + min(15.0, c.volume24h / 120000000.0)).clamp(20.0, 99.5).toStringAsFixed(1));
  }

  /// محرك الفتح التلقائي للصفقات عالية الدقة
  void _runAutoOpenEngine() {
    if (!botRunning || !autoTradeEnabled) return;
    if (positions.length >= maxAutoPositions) return;

    final now = DateTime.now();
    if (_lastAutoOpenAt != null && now.difference(_lastAutoOpenAt!).inSeconds < 8) {
      return;
    }

    final candidates = filteredCoins.where((c) {
      if (c.aiSuccessPct < 78.0) return false;
      final alreadyOpen = positions.any((p) => p.symbol == c.symbol && p.exchange == selectedEx);
      return !alreadyOpen;
    }).toList();

    if (candidates.isEmpty) return;

    final best = candidates.first;
    final useMargin = min(marginPerTrade, capitalUsdt);
    if (useMargin < 1.0) return;

    _lastAutoOpenAt = now;
    _openPosition(best, isAuto: true, silent: true);
  }

  void _checkPositionsRules() {
    final pendingClose = <MapEntry<ActivePosition, String>>[];
    for (final p in positions) {
      final coin = coins.firstWhere((c) => c.symbol == p.symbol, orElse: () => coins.first);
      final cur = coin.priceOf(p.exchange);
      final r = p.roi(cur);
      if (r > p.peakRoi) p.peakRoi = r;

      if (r <= p.slRoi) {
        pendingClose.add(MapEntry(p, 'وقف خسارة (-50%)'));
        continue;
      }

      if (trendProfitBoost && r >= p.targetRoi * 0.9) {
        final mult = stopRecoveryPool > 0 ? 1.5 : 1.25;
        final nextT = (p.targetRoi * mult).clamp(200.0, 1200.0);
        if (nextT > p.targetRoi) {
          p.targetRoi = double.parse(nextT.toStringAsFixed(1));
          p.extended = true;
        }
      }

      if (p.extended && p.peakRoi >= 200.0 && (p.peakRoi - r) >= 25.0) {
        pendingClose.add(MapEntry(p, 'ربح مضاعف مؤمّن'));
      }
    }

    for (final e in pendingClose) {
      _closePosition(e.key, reason: e.value);
    }
  }

  List<MarketCoin> get filteredCoins {
    final q = searchQuery.trim().toLowerCase();
    final list = coins.where((c) {
      if (c.isStableOrDead) return false;
      if (q.isEmpty) return true;
      return c.symbol.toLowerCase().contains(q) || c.name.toLowerCase().contains(q);
    }).toList();
    list.sort((a, b) => b.score.compareTo(a.score));
    return list;
  }

  MarketCoin? get bestHighAccuracyCoin {
    final high = filteredCoins.where((c) => c.aiSuccessPct >= 78.0).toList();
    if (high.isNotEmpty) return high.first;
    return filteredCoins.isNotEmpty ? filteredCoins.first : null;
  }

  void _openPosition(MarketCoin c, {bool isAuto = false, bool silent = false}) {
    final useMargin = min(marginPerTrade, capitalUsdt);
    if (useMargin <= 0.5) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('رصيد رأس المال غير كافٍ لفتح صفقة جديدة')),
        );
      }
      return;
    }

    final entry = c.priceOf(selectedEx);
    final initTarget = stopRecoveryPool > 0 ? 220.0 : 200.0;

    setState(() {
      positions.insert(
        0,
        ActivePosition(
          id: '${DateTime.now().microsecondsSinceEpoch}',
          exchange: selectedEx,
          symbol: c.symbol,
          name: c.name,
          side: c.side,
          tf: timeframe,
          entryPrice: entry,
          leverage: leverage,
          marginUsdt: useMargin,
          slRoi: -50.0,
          targetRoi: initTarget,
          isAutoOpened: isAuto,
          openedAt: DateTime.now(),
        ),
      );
      if (isAuto) {
        learningNotes.insert(
          0,
          '🤖 فتح تلقائي: ${c.symbol} (${c.side} ${timeframe}) بنجاح AI ${c.aiSuccessPct}% وسعر \$${formatPrice(entry)}.',
        );
      }
    });

    if (!silent && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم فتح ${c.side} على ${c.symbol} (${selectedEx.title}) بسعر \$${formatPrice(entry)} | هامش ${useMargin.toStringAsFixed(2)}\$'),
          backgroundColor: c.side == 'LONG' ? Colors.green[800] : Colors.red[800],
        ),
      );
    }
  }

  void _closePosition(ActivePosition pos, {String reason = 'إغلاق يدوي'}) {
    final coin = coins.firstWhere((c) => c.symbol == pos.symbol, orElse: () => coins.first);
    final exitP = coin.priceOf(pos.exchange);
    double r = pos.roi(exitP);
    if (reason.contains('وقف خسارة')) r = max(r, pos.slRoi);
    final pnl = (r / 100.0) * pos.marginUsdt;

    setState(() {
      positions.removeWhere((x) => x.id == pos.id);
      capitalUsdt = max(0.0, capitalUsdt + pnl);

      String lessonText;
      if (pnl > 0) {
        if (stopRecoveryPool > 0) {
          final recovered = min(stopRecoveryPool, pnl);
          stopRecoveryPool = max(0.0, stopRecoveryPool - pnl);
          lessonText = 'صفقة رابحة (${r.toStringAsFixed(1)}%) في ${pos.side} على ${pos.tf}: تعويض ${recovered.toStringAsFixed(2)}\$ من صندوق الستوب، ورأس المال أصبح ${capitalUsdt.toStringAsFixed(2)}\$.';
        } else {
          lessonText = 'صفقة رابحة (${r.toStringAsFixed(1)}%) في ${pos.side} على ${pos.tf}: تعزيز ثقة الزخم في نفس الاتجاه.';
        }
        if (selfLearningEnabled) {
          adaptFactor = (adaptFactor + 0.02).clamp(0.40, 1.50);
        }
      } else {
        stopRecoveryPool += pnl.abs();
        lessonText = 'إغلاق على ستوب ${r.toStringAsFixed(1)}% في ${pos.symbol} (${pos.tf}): إضافة ${pnl.abs().toStringAsFixed(2)}\$ لصندوق التعويض وتخفيف معامل التكيف لتفادي الإشارات المتأخرة.';
        if (selfLearningEnabled) {
          adaptFactor = (adaptFactor - 0.03).clamp(0.40, 1.50);
        }
      }

      final log = ClosedTradeLog(
        symbol: pos.symbol,
        name: pos.name,
        exchange: pos.exchange,
        side: pos.side,
        tf: pos.tf,
        entryPrice: pos.entryPrice,
        exitPrice: exitP,
        leverage: pos.leverage,
        marginUsdt: pos.marginUsdt,
        roiPct: r,
        pnlUsdt: pnl,
        reason: reason,
        lesson: lessonText,
        closedAt: DateTime.now(),
      );
      closedTrades.insert(0, log);
      learningNotes.insert(0, '${log.isWin ? "✅" : "❌"} ${log.symbol} (${log.side} ${log.tf}): ${log.lesson}');
      alertDismissed = false;
    });
  }

  int get winsCount => closedTrades.where((e) => e.isWin).length;
  int get lossesCount => closedTrades.length - winsCount;
  double get winRate => closedTrades.isEmpty ? 0.0 : (winsCount / closedTrades.length) * 100.0;

  Future<void> _copyLogJson() async {
    await Clipboard.setData(
      ClipboardData(
        text: jsonEncode({
          'capital_usdt': double.parse(capitalUsdt.toStringAsFixed(2)),
          'stop_recovery_pool_usdt': double.parse(stopRecoveryPool.toStringAsFixed(2)),
          'win_rate_pct': double.parse(winRate.toStringAsFixed(1)),
          'adapt_factor': adaptFactor,
          'auto_trade': autoTradeEnabled,
          'trades': closedTrades.take(100).map((e) => e.toJson()).toList(),
        }),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ السجل الكامل للتحليل')),
    );
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _ws?.close();
    _marketSyncTimer?.cancel();
    _tickTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = filteredCoins;
    final alertCoin = bestHighAccuracyCoin;

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF131820),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Ayman Crypto Pro ⚡', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              Text(
                'رأس المال: ${capitalUsdt.toStringAsFixed(2)}\$ | تلقائي: ${autoTradeEnabled ? "ON" : "OFF"} | ${selectedEx.title}',
                style: const TextStyle(fontSize: 10.5, color: Color(0xFFFCD535)),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'فتح تلقائي للصفقات',
              icon: Icon(
                Icons.smart_toy,
                color: autoTradeEnabled ? Colors.greenAccent : Colors.white38,
              ),
              onPressed: () {
                setState(() {
                  autoTradeEnabled = !autoTradeEnabled;
                  if (autoTradeEnabled) _runAutoOpenEngine();
                });
              },
            ),
            DropdownButton<Exchange>(
              value: selectedEx,
              dropdownColor: const Color(0xFF1E2329),
              underline: const SizedBox.shrink(),
              items: Exchange.values
                  .map((e) => DropdownMenuItem(value: e, child: Text(e.title, style: const TextStyle(fontSize: 12))))
                  .toList(),
              onChanged: (e) {
                if (e != null) {
                  setState(() {
                    selectedEx = e;
                    for (final c in coins) {
                      _computeCoinMetrics(c);
                    }
                  });
                }
              },
            ),
            Switch(
              value: botRunning,
              activeColor: Colors.greenAccent,
              onChanged: (v) => setState(() => botRunning = v),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            indicatorColor: const Color(0xFFFCD535),
            labelColor: const Color(0xFFFCD535),
            unselectedLabelColor: Colors.white60,
            tabs: [
              const Tab(text: 'سكالبينج سريع'),
              Tab(text: 'صفقاتي النشطة (${positions.length})'),
              const Tab(text: 'التعلم الذكي'),
              const Tab(text: 'التكيف والمنصات'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (!alertDismissed && alertCoin != null && alertCoin.aiSuccessPct >= 75.0)
              Dismissible(
                key: ValueKey('alert_${alertCoin.symbol}_${alertCoin.side}'),
                onDismissed: (_) => setState(() => alertDismissed = true),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF12291E),
                    border: Border(bottom: BorderSide(color: Colors.greenAccent.withOpacity(0.45))),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.bolt, color: Colors.greenAccent, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'فرصة عالية الدقة: ${alertCoin.symbol} (${alertCoin.side}) • نجاح AI ${alertCoin.aiSuccessPct}%',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.greenAccent),
                            ),
                            Text(
                              'سعر ${selectedEx.title}: \$${formatPrice(alertCoin.priceOf(selectedEx))} | صعود ${alertCoin.upwardProb}% | RSI ${alertCoin.rsi}',
                              style: const TextStyle(fontSize: 11, color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFCD535)),
                        onPressed: () => _openPosition(alertCoin),
                        child: const Text('دخول', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 11)),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildScalpingListTab(list),
                  _buildActiveAndHistoryTab(),
                  _buildSmartLearningTab(),
                  _buildAdaptationTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScalpingListTab(List<MarketCoin> list) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'بحث سريع في جميع العملات (BTC, ETH, SOL, PEPE, SUI, KAIA, SOSO)...',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              filled: true,
              fillColor: const Color(0xFF171C24),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
            onChanged: (v) => setState(() => searchQuery = v),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            children: timeframes.map((tf) {
              final active = tf == timeframe;
              return Padding(
                padding: const EdgeInsets.only(left: 6),
                child: ChoiceChip(
                  label: Text('فريم $tf'),
                  selected: active,
                  selectedColor: const Color(0xFFFCD535),
                  labelStyle: TextStyle(color: active ? Colors.black : Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                  onSelected: (_) => setState(() {
                    timeframe = tf;
                    for (final c in coins) {
                      _computeCoinMetrics(c);
                    }
                  }),
                ),
              );
            }).toList(),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: list.length,
            itemBuilder: (context, idx) {
              final c = list[idx];
              final isLong = c.side == 'LONG';
              final isHigh = c.aiSuccessPct >= 78.0;
              final p = c.priceOf(selectedEx);
              final chgColor = c.change24h >= 0 ? Colors.greenAccent : Colors.redAccent;

              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                color: isHigh ? const Color(0xFF15251E) : const Color(0xFF171C24),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: isHigh ? Colors.greenAccent.withOpacity(0.5) : Colors.white10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isLong ? Colors.green[700] : Colors.red[700],
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () => _openPosition(c),
                        child: Text(
                          '${c.side} $timeframe',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    c.name,
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: (isLong ? Colors.greenAccent : Colors.orangeAccent).withOpacity(0.15),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: (isLong ? Colors.greenAccent : Colors.orangeAccent).withOpacity(0.7)),
                                  ),
                                  child: Text(
                                    'صعود ${c.upwardProb.toStringAsFixed(1)}%',
                                    style: TextStyle(
                                      color: isLong ? Colors.greenAccent : Colors.orangeAccent,
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Text(
                                  '${selectedEx.title}: \$${formatPrice(p)}',
                                  style: const TextStyle(fontSize: 11, color: Colors.white),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '24h: ${c.change24h >= 0 ? "+" : ""}${c.change24h.toStringAsFixed(2)}%',
                                  style: TextStyle(fontSize: 11, color: chgColor, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'نجاح AI: ${c.aiSuccessPct.toStringAsFixed(1)}% | RSI: ${c.rsi.toStringAsFixed(1)}',
                              style: const TextStyle(fontSize: 10.5, color: Colors.white60),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildActiveAndHistoryTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Expanded(child: _statBox('النشطة الآن', '${positions.length}', Colors.cyanAccent)),
              const SizedBox(width: 6),
              Expanded(child: _statBox('رابحة', '$winsCount', Colors.greenAccent)),
              const SizedBox(width: 6),
              Expanded(child: _statBox('خاسرة', '$lossesCount', Colors.redAccent)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.copy, color: Color(0xFFFCD535)),
              label: const Text('نسخ سجل الصفقات لإرساله هنا', style: TextStyle(color: Color(0xFFFCD535))),
              onPressed: _copyLogJson,
            ),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              ...positions.map((p) {
                final coin = coins.firstWhere((c) => c.symbol == p.symbol, orElse: () => coins.first);
                final cur = coin.priceOf(p.exchange);
                final r = p.roi(cur);
                final pnlVal = p.pnl(cur);
                final prog = p.progressToTarget(cur);
                final rColor = r >= 0 ? Colors.greenAccent : Colors.redAccent;

                return Card(
                  color: const Color(0xFF1D2430),
                  margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: rColor.withOpacity(0.45)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '${p.isAutoOpened ? "🤖 " : ""}${p.symbol} • ${p.side} (${p.leverage.toInt()}x) • ${p.tf}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            Row(
                              children: [
                                Text(
                                  '${r >= 0 ? "+" : ""}${r.toStringAsFixed(1)}% (${pnlVal >= 0 ? "+" : ""}${pnlVal.toStringAsFixed(2)}\$)',
                                  style: TextStyle(color: rColor, fontWeight: FontWeight.bold, fontSize: 12),
                                ),
                                IconButton(
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  icon: const Icon(Icons.close, color: Colors.redAccent, size: 20),
                                  onPressed: () => _closePosition(p, reason: 'إغلاق يدوي'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'دخول: \$${formatPrice(p.entryPrice)} | وصلت إلى: \$${formatPrice(cur)}',
                          style: const TextStyle(fontSize: 11.5, color: Colors.white),
                        ),
                        Text(
                          'الهدف: +${p.targetRoi.toStringAsFixed(0)}%${p.extended ? " ⚡(مضاعف للاتجاه)" : ""} | الستوب: -50% | تقدم الهدف: ${prog.toStringAsFixed(0)}%',
                          style: const TextStyle(fontSize: 11, color: Color(0xFFFCD535)),
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: (prog / 100.0).clamp(0.0, 1.0),
                          backgroundColor: Colors.white12,
                          color: r >= 0 ? Colors.greenAccent : Colors.redAccent,
                        ),
                      ],
                    ),
                  ),
                );
              }),
              ...closedTrades.map((h) => ListTile(
                    leading: Icon(h.isWin ? Icons.check_circle : Icons.cancel, color: h.isWin ? Colors.greenAccent : Colors.redAccent),
                    title: Text('${h.symbol} • ${h.side} (${h.reason})'),
                    subtitle: Text(
                      'دخول \$${formatPrice(h.entryPrice)} -> إغلاق \$${formatPrice(h.exitPrice)} | ${h.pnlUsdt >= 0 ? "+" : ""}${h.pnlUsdt.toStringAsFixed(2)}\$',
                      style: const TextStyle(fontSize: 11),
                    ),
                    trailing: Text(
                      '${h.roiPct >= 0 ? "+" : ""}${h.roiPct.toStringAsFixed(1)}%',
                      style: TextStyle(color: h.isWin ? Colors.greenAccent : Colors.redAccent, fontWeight: FontWeight.bold),
                    ),
                  )),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSmartLearningTab() {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _statBox('رأس المال الحالي', '${capitalUsdt.toStringAsFixed(2)}\$', Colors.greenAccent)),
              const SizedBox(width: 8),
              Expanded(child: _statBox('نسبة النجاح', '${winRate.toStringAsFixed(1)}%', const Color(0xFFFCD535))),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _statBox('صندوق تعويض الستوب', '${stopRecoveryPool.toStringAsFixed(2)}\$', Colors.orangeAccent)),
              const SizedBox(width: 8),
              Expanded(child: _statBox('معامل التعلم الذكي', '${adaptFactor.toStringAsFixed(2)}x', Colors.cyanAccent)),
            ],
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            value: selfLearningEnabled,
            contentPadding: EdgeInsets.zero,
            title: const Text('تطوير الذات تلقائياً بعد كل صفقة', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            subtitle: const Text('يحدّث معامل التكيف ونسبة النجاح بناءً على نتائج الصفقات والستوب', style: TextStyle(fontSize: 11)),
            onChanged: (v) => setState(() => selfLearningEnabled = v),
          ),
          const Divider(color: Colors.white12),
          const Text('ماذا تعلّم البوت من الصفقات:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFFFCD535))),
          const SizedBox(height: 6),
          Expanded(
            child: ListView.builder(
              itemCount: learningNotes.length,
              itemBuilder: (_, i) => Card(
                color: const Color(0xFF171C24),
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text(learningNotes[i], style: const TextStyle(fontSize: 12, height: 1.4)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAdaptationTab() {
    final live = isLiveAccount[selectedEx] ?? true;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('إعدادات الفتح التلقائي والتكيف والمنصات', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFFFCD535))),
          const SizedBox(height: 8),
          SwitchListTile(
            value: autoTradeEnabled,
            title: const Text('فتح الصفقات تلقائياً للفرص عالية الدقة'),
            subtitle: const Text('يفتح الصفقات آلياً عندما تتوفر إشارة قوية وحد أقصى 6 صفقات نشطة'),
            onChanged: (v) => setState(() {
              autoTradeEnabled = v;
              if (v) _runAutoOpenEngine();
            }),
          ),
          SwitchListTile(
            value: trendProfitBoost,
            title: const Text('مضاعفة الربح عند استمرار الاتجاه لتعويض الستوب'),
            subtitle: const Text('الستوب ثابت عند -50% والربح يبدأ من 200%+ ويتضاعف لتعويض الخسائر'),
            onChanged: (v) => setState(() => trendProfitBoost = v),
          ),
          const SizedBox(height: 8),
          Text('معامل التكيف: ${adaptFactor.toStringAsFixed(2)}x', style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold)),
          Slider(
            value: adaptFactor,
            min: 0.40,
            max: 1.50,
            divisions: 22,
            activeColor: const Color(0xFFFCD535),
            onChanged: (v) => setState(() {
              adaptFactor = double.parse(v.toStringAsFixed(2));
              for (final c in coins) {
                _computeCoinMetrics(c);
              }
            }),
          ),
          Text('الرافعة المالية: ${leverage.toInt()}x', style: const TextStyle(color: Color(0xFFFCD535), fontWeight: FontWeight.bold)),
          Slider(
            value: leverage,
            min: 5,
            max: 100,
            divisions: 19,
            activeColor: Colors.greenAccent,
            onChanged: (v) => setState(() => leverage = v),
          ),
          Text('هامش الصفقة: ${marginPerTrade.toStringAsFixed(1)}\$ (من رأس المال ${capitalUsdt.toStringAsFixed(2)}\$)',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          Slider(
            value: marginPerTrade.clamp(2.0, max(5.0, capitalUsdt)),
            min: 2.0,
            max: max(5.0, capitalUsdt),
            activeColor: Colors.orangeAccent,
            onChanged: (v) => setState(() => marginPerTrade = double.parse(v.toStringAsFixed(1))),
          ),
          const Divider(color: Colors.white12),
          SwitchListTile(
            value: live,
            title: Text('حساب ${selectedEx.title}: ${live ? "حقيقي (LIVE)" : "تجريبي (TESTNET)"}'),
            onChanged: (v) => setState(() => isLiveAccount[selectedEx] = v),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              icon: const Icon(Icons.sync, color: Colors.black),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFCD535)),
              label: const Text('مزامنة الأسعار الفعلية الآن (Binance / Bybit / OKX)', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
              onPressed: _syncLiveMarketsAndExpandCoins,
            ),
          ),
        ],
      ),
    );
  }

  Widget _statBox(String title, String val, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF171C24),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        children: [
          Text(title, style: const TextStyle(fontSize: 11, color: Colors.white60), overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Text(val, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }
}
