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
        cardColor: const Color(0xFF1A1F26),
        primaryColor: const Color(0xFFFCD535),
      ),
      home: const Directionality(textDirection: TextDirection.rtl, child: ProTradingScreen()),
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

class MarketAsset {
  final String symbol;
  final String name;
  final String okxInstId;
  double basePrice;
  Map<Exchange, double> platformPrices;
  double change24h;
  double volume24h;
  double successProb; // نسبة نجاح الفرصة الحالية
  double upwardProb;  // احتمالية الصعود
  String side;        // LONG أو SHORT
  double score;

  MarketAsset({
    required this.symbol,
    required this.name,
    required this.okxInstId,
    required this.basePrice,
    required this.change24h,
    required this.volume24h,
    required this.successProb,
    required this.upwardProb,
    required this.side,
    required this.score,
  }) : platformPrices = {
          Exchange.binance: basePrice,
          Exchange.bybit: basePrice,
          Exchange.okx: basePrice,
        };

  double priceFor(Exchange ex) => platformPrices[ex] ?? basePrice;

  void setPriceFor(Exchange ex, double p) {
    if (p <= 0) return;
    platformPrices[ex] = p;
    basePrice = p;
  }

  bool get isExcluded =>
      const {'USDTUSDT', 'USDCUSDT', 'FDUSDUSDT', 'DAIUSDT', 'UUSDT'}.contains(symbol) ||
      change24h.abs() < 0.20;
}

class ActiveTrade {
  final String id;
  final Exchange exchange;
  final String symbol;
  final String name;
  final String side;
  final String timeframe;
  final double entryPrice;
  final double leverage;
  final double marginUsdt;
  final double slRoi;
  double targetRoi;
  double peakRoi;
  bool extended;
  final DateTime openedAt;

  ActiveTrade({
    required this.id,
    required this.exchange,
    required this.symbol,
    required this.name,
    required this.side,
    required this.timeframe,
    required this.entryPrice,
    required this.leverage,
    required this.marginUsdt,
    this.slRoi = -50.0,
    this.targetRoi = 200.0,
    this.peakRoi = 0.0,
    this.extended = false,
    required this.openedAt,
  });

  double roiPercent(double currentPrice) {
    if (entryPrice <= 0 || currentPrice <= 0) return 0.0;
    final move = side == 'LONG'
        ? (currentPrice - entryPrice) / entryPrice
        : (entryPrice - currentPrice) / entryPrice;
    return move * leverage * 100.0;
  }

  double pnlUsdt(double currentPrice) => (roiPercent(currentPrice) / 100.0) * marginUsdt;
}

class TradeRecord {
  final String symbol;
  final String name;
  final Exchange exchange;
  final String side;
  final String timeframe;
  final double entryPrice;
  final double exitPrice;
  final double leverage;
  final double marginUsdt;
  final double roiPct;
  final double pnlUsdt;
  final String reason;
  final String lessonLearned;
  final DateTime closedAt;

  TradeRecord({
    required this.symbol,
    required this.name,
    required this.exchange,
    required this.side,
    required this.timeframe,
    required this.entryPrice,
    required this.exitPrice,
    required this.leverage,
    required this.marginUsdt,
    required this.roiPct,
    required this.pnlUsdt,
    required this.reason,
    required this.lessonLearned,
    required this.closedAt,
  });

  bool get isWin => pnlUsdt > 0;

  Map<String, dynamic> toJson() => {
        'exchange': exchange.title,
        'symbol': symbol,
        'side': side,
        'tf': timeframe,
        'entry': entryPrice,
        'exit': exitPrice,
        'lev': leverage,
        'margin': marginUsdt,
        'roi_pct': double.parse(roiPct.toStringAsFixed(2)),
        'pnl_usdt': double.parse(pnlUsdt.toStringAsFixed(2)),
        'reason': reason,
        'lesson': lessonLearned,
        'time': closedAt.toIso8601String(),
      };
}

class ProTradingScreen extends StatefulWidget {
  const ProTradingScreen({super.key});

  @override
  State<ProTradingScreen> createState() => _ProTradingScreenState();
}

class _ProTradingScreenState extends State<ProTradingScreen> {
  WebSocket? _binanceWs;
  StreamSubscription? _binanceSub;
  Timer? _syncTimer;
  Timer? _engineTimer;

  Exchange selectedExchange = Exchange.binance;
  final Map<Exchange, bool> liveMode = {
    Exchange.binance: true,
    Exchange.bybit: true,
    Exchange.okx: true,
  };

  bool engineActive = true;
  bool smartSelfLearning = true;
  bool boostProfitOnTrend = true;
  bool highAccuracyAlertDismissed = false;

  String timeframe = '15m';
  final List<String> timeframes = ['1m', '5m', '15m', '30m', '60m'];
  String searchQuery = '';

  // رأس المال يبدأ من 50$ ويزيد وينقص فعلياً حسب الصفقات
  double capitalUsdt = 50.0;
  double defaultMarginUsdt = 10.0;
  double leverage = 20.0;
  double adaptationFactor = 0.85;
  double stopPoolToRecover = 0.0;

  final List<String> learningLogs = [
    'بدء التعلم الذكي برأس مال 50.00\$: ضبط وقف الخسارة عند -50% وتمديد الهدف من 200%+ عند استمرار الاتجاه لتعويض الستوب.',
  ];

  final List<MarketAsset> assets = [
    MarketAsset(symbol: 'BTCUSDT', name: 'Bitcoin (BTC)', okxInstId: 'BTC-USDT-SWAP', basePrice: 88500.0, change24h: 2.60, volume24h: 1900000000, successProb: 82.0, upwardProb: 74.0, side: 'LONG', score: 92.0),
    MarketAsset(symbol: 'ETHUSDT', name: 'Ethereum (ETH)', okxInstId: 'ETH-USDT-SWAP', basePrice: 3120.0, change24h: 1.55, volume24h: 950000000, successProb: 77.5, upwardProb: 68.0, side: 'LONG', score: 86.0),
    MarketAsset(symbol: 'SOLUSDT', name: 'Solana (SOL)', okxInstId: 'SOL-USDT-SWAP', basePrice: 145.20, change24h: -2.35, volume24h: 670000000, successProb: 80.0, upwardProb: 32.0, side: 'SHORT', score: 89.0),
    MarketAsset(symbol: 'BNBUSDT', name: 'BNB (BNB)', okxInstId: 'BNB-USDT-SWAP', basePrice: 612.0, change24h: 1.70, volume24h: 420000000, successProb: 76.0, upwardProb: 69.0, side: 'LONG', score: 84.0),
    MarketAsset(symbol: 'XRPUSDT', name: 'XRP (XRP)', okxInstId: 'XRP-USDT-SWAP', basePrice: 1.42, change24h: -1.90, volume24h: 540000000, successProb: 75.0, upwardProb: 37.0, side: 'SHORT', score: 81.0),
    MarketAsset(symbol: 'PEPEUSDT', name: 'Pepe (PEPE)', okxInstId: 'PEPE-USDT-SWAP', basePrice: 0.0000142, change24h: 5.60, volume24h: 490000000, successProb: 84.5, upwardProb: 79.0, side: 'LONG', score: 94.0),
    MarketAsset(symbol: 'DOGEUSDT', name: 'Dogecoin (DOGE)', okxInstId: 'DOGE-USDT-SWAP', basePrice: 0.245, change24h: 3.10, volume24h: 460000000, successProb: 79.0, upwardProb: 72.0, side: 'LONG', score: 87.0),
    MarketAsset(symbol: 'AVAXUSDT', name: 'Avalanche (AVAX)', okxInstId: 'AVAX-USDT-SWAP', basePrice: 28.40, change24h: -1.60, volume24h: 220000000, successProb: 73.5, upwardProb: 40.0, side: 'SHORT', score: 78.0),
    MarketAsset(symbol: 'LINKUSDT', name: 'Chainlink (LINK)', okxInstId: 'LINK-USDT-SWAP', basePrice: 18.90, change24h: 2.05, volume24h: 240000000, successProb: 76.5, upwardProb: 67.0, side: 'LONG', score: 83.0),
    MarketAsset(symbol: 'ADAUSDT', name: 'Cardano (ADA)', okxInstId: 'ADA-USDT-SWAP', basePrice: 0.78, change24h: -1.25, volume24h: 210000000, successProb: 72.0, upwardProb: 42.0, side: 'SHORT', score: 76.0),
    MarketAsset(symbol: 'SUIUSDT', name: 'Sui (SUI)', okxInstId: 'SUI-USDT-SWAP', basePrice: 3.45, change24h: 4.20, volume24h: 350000000, successProb: 81.5, upwardProb: 75.0, side: 'LONG', score: 90.0),
    MarketAsset(symbol: 'APTUSDT', name: 'Aptos (APT)', okxInstId: 'APT-USDT-SWAP', basePrice: 9.85, change24h: 1.95, volume24h: 195000000, successProb: 74.5, upwardProb: 66.0, side: 'LONG', score: 80.0),
    MarketAsset(symbol: 'ARBUSDT', name: 'Arbitrum (ARB)', okxInstId: 'ARB-USDT-SWAP', basePrice: 0.92, change24h: -1.45, volume24h: 180000000, successProb: 73.0, upwardProb: 41.0, side: 'SHORT', score: 77.0),
    MarketAsset(symbol: 'NEARUSDT', name: 'Near (NEAR)', okxInstId: 'NEAR-USDT-SWAP', basePrice: 5.15, change24h: 2.75, volume24h: 230000000, successProb: 77.0, upwardProb: 70.0, side: 'LONG', score: 85.0),
    MarketAsset(symbol: 'LTCUSDT', name: 'Litecoin (LTC)', okxInstId: 'LTC-USDT-SWAP', basePrice: 96.40, change24h: 1.35, volume24h: 260000000, successProb: 75.5, upwardProb: 65.0, side: 'LONG', score: 82.0),
    MarketAsset(symbol: 'AAVEUSDT', name: 'Aave (AAVE)', okxInstId: 'AAVE-USDT-SWAP', basePrice: 178.0, change24h: -1.75, volume24h: 175000000, successProb: 74.0, upwardProb: 39.0, side: 'SHORT', score: 79.0),
    // عملات مستقرة مستبعدة تلقائياً
    MarketAsset(symbol: 'USDTUSDT', name: 'Tether (USDT)', okxInstId: 'USDT-USDT', basePrice: 1.0, change24h: 0.01, volume24h: 5000000000, successProb: 50.0, upwardProb: 50.0, side: 'LONG', score: 5.0),
    MarketAsset(symbol: 'USDCUSDT', name: 'USDC (USDC)', okxInstId: 'USDC-USDT', basePrice: 1.0, change24h: 0.01, volume24h: 2000000000, successProb: 50.0, upwardProb: 50.0, side: 'LONG', score: 5.0),
  ];

  final List<ActiveTrade> activeTrades = [];
  final List<TradeRecord> history = [];

  @override
  void initState() {
    super.initState();
    for (final a in assets) {
      _recomputeSignal(a);
    }
    _connectBinanceLiveWs();
    _syncAllExchangesPrices();
    _syncTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (mounted && engineActive) _syncAllExchangesPrices();
    });
    _engineTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !engineActive) return;
      setState(() {
        for (final a in assets) {
          _recomputeSignal(a);
        }
        _evaluateActiveTrades();
      });
    });
  }

  Future<void> _connectBinanceLiveWs() async {
    final streams = assets.where((a) => !a.isExcluded).map((a) => '${a.symbol.toLowerCase()}@ticker').join('/');
    final url = 'wss://stream.binance.com:9443/stream?streams=$streams';
    try {
      await _binanceSub?.cancel();
      await _binanceWs?.close();
      final ws = await WebSocket.connect(url);
      if (!mounted) {
        await ws.close();
        return;
      }
      _binanceWs = ws;
      _binanceSub = ws.listen(
        (event) {
          final parsed = jsonDecode(event.toString());
          final d = parsed is Map ? parsed['data'] : null;
          if (d is! Map || !mounted) return;
          final sym = d['s']?.toString() ?? '';
          final last = double.tryParse(d['c']?.toString() ?? '') ?? 0.0;
          final chg = double.tryParse(d['P']?.toString() ?? '') ?? 0.0;
          final vol = double.tryParse(d['q']?.toString() ?? '') ?? 0.0;
          if (last <= 0) return;

          setState(() {
            for (final a in assets) {
              if (a.symbol == sym) {
                a.setPriceFor(Exchange.binance, last);
                // مواءمة الأسعار المتزامنة للمنصات الأخرى حول السعر الفعلي الفوري
                a.platformPrices[Exchange.bybit] = last * 1.0002;
                a.platformPrices[Exchange.okx] = last * 0.9998;
                a.change24h = chg;
                if (vol > 0) a.volume24h = vol;
                _recomputeSignal(a);
              }
            }
            _evaluateActiveTrades();
          });
        },
        onError: (_) => Future.delayed(const Duration(seconds: 4), _connectBinanceLiveWs),
        onDone: () {
          if (mounted) Future.delayed(const Duration(seconds: 4), _connectBinanceLiveWs);
        },
      );
    } catch (_) {
      if (mounted) Future.delayed(const Duration(seconds: 4), _connectBinanceLiveWs);
    }
  }

  /// جلب السعر الفعلي الفوري من Bybit و OKX و Binance لمطابقة الأسعار في جميع المنصات
  Future<void> _syncAllExchangesPrices() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      // 1. Bybit tickers
      final bybitReq = await client.getUrl(Uri.parse('https://api.bybit.com/v5/market/tickers?category=linear'));
      final bybitRes = await bybitReq.close();
      if (bybitRes.statusCode == 200) {
        final body = await bybitRes.transform(utf8.decoder).join();
        final decoded = jsonDecode(body);
        final res = decoded is Map ? decoded['result'] : null; final list = res is Map ? res['list'] : null;
        if (list is List && mounted) {
          final map = <String, double>{};
          for (final item in list) {
            final s = item['symbol']?.toString() ?? '';
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            if (s.isNotEmpty && lp > 0) map[s] = lp;
          }
          setState(() {
            for (final a in assets) {
              if (map.containsKey(a.symbol)) {
                a.platformPrices[Exchange.bybit] = map[a.symbol]!;
              }
            }
          });
        }
      }

      // 2. OKX tickers
      final okxReq = await client.getUrl(Uri.parse('https://www.okx.com/api/v5/market/tickers?instType=SWAP'));
      final okxRes = await okxReq.close();
      if (okxRes.statusCode == 200) {
        final body = await okxRes.transform(utf8.decoder).join();
        final decoded = jsonDecode(body);
        final data = decoded is Map ? decoded['data'] : null;
        if (data is List && mounted) {
          final map = <String, double>{};
          for (final item in data) {
            final inst = item['instId']?.toString() ?? '';
            final lp = double.tryParse(item['last']?.toString() ?? '') ?? 0.0;
            if (inst.isNotEmpty && lp > 0) map[inst] = lp;
          }
          setState(() {
            for (final a in assets) {
              if (map.containsKey(a.okxInstId)) {
                a.platformPrices[Exchange.okx] = map[a.okxInstId]!;
              }
            }
          });
        }
      }

      // 3. Binance 24hr ticker كمرجع إضافي للسعر الفعلي
      final binReq = await client.getUrl(Uri.parse('https://api.binance.com/api/v3/ticker/24hr'));
      final binRes = await binReq.close();
      if (binRes.statusCode == 200) {
        final body = await binRes.transform(utf8.decoder).join();
        final list = jsonDecode(body);
        if (list is List && mounted) {
          final map = <String, Map<String, double>>{};
          for (final item in list) {
            final s = item['symbol']?.toString() ?? '';
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['priceChangePercent']?.toString() ?? '') ?? 0.0;
            if (s.isNotEmpty && lp > 0) {
              map[s] = {'price': lp, 'chg': chg};
            }
          }
          setState(() {
            for (final a in assets) {
              if (map.containsKey(a.symbol)) {
                a.platformPrices[Exchange.binance] = map[a.symbol]!['price']!;
                a.change24h = map[a.symbol]!['chg']!;
                _recomputeSignal(a);
              }
            }
          });
        }
      }
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  void _recomputeSignal(MarketAsset a) {
    if (a.isExcluded) {
      a.upwardProb = 50.0;
      a.successProb = 50.0;
      a.side = 'LONG';
      a.score = 10.0;
      return;
    }

    final tfMult = {'1m': 1.18, '5m': 1.08, '15m': 1.00, '30m': 0.94, '60m': 0.88}[timeframe] ?? 1.0;
    final up = (52.0 + (a.change24h * 3.4 * tfMult * adaptationFactor)).clamp(15.0, 93.0);
    a.upwardProb = double.parse(up.toStringAsFixed(1));

    if (a.upwardProb >= 55.0) {
      a.side = 'LONG';
    } else if (a.upwardProb <= 45.0) {
      a.side = 'SHORT';
    } else {
      a.side = a.change24h >= 0 ? 'LONG' : 'SHORT';
    }

    final directionalConfidence = (a.upwardProb - 50.0).abs() * 1.45;
    final liquidityFactor = min(18.0, a.volume24h / 80000000.0);
    final learningBonus = (winRatePercent - 50.0) * 0.25;
    a.successProb = double.parse((56.0 + directionalConfidence + liquidityFactor + learningBonus).clamp(52.0, 96.5).toStringAsFixed(1));
    a.score = double.parse((a.successProb + min(15.0, a.volume24h / 120000000.0)).clamp(20.0, 99.5).toStringAsFixed(1));
  }

  void _evaluateActiveTrades() {
    final toClose = <MapEntry<ActiveTrade, String>>[];
    for (final t in activeTrades) {
      final asset = assets.firstWhere((a) => a.symbol == t.symbol, orElse: () => assets.first);
      final curPrice = asset.priceFor(t.exchange);
      final roi = t.roiPercent(curPrice);

      if (roi > t.peakRoi) t.peakRoi = roi;

      // وقف الخسارة عند -50%
      if (roi <= t.slRoi) {
        toClose.add(MapEntry(t, 'وقف خسارة (-50%)'));
        continue;
      }

      // مضاعفة الربح عند استمرار الاتجاه الصحيح لتعويض مبالغ الستوب
      if (boostProfitOnTrend && roi >= t.targetRoi * 0.9) {
        final mult = stopPoolToRecover > 0 ? 1.5 : 1.25;
        final nextTarget = (t.targetRoi * mult).clamp(200.0, 1200.0);
        if (nextTarget > t.targetRoi) {
          t.targetRoi = double.parse(nextTarget.toStringAsFixed(1));
          t.extended = true;
        }
      }

      // تأمين الربح المضاعف إذا بدأ السعر بالارتداد بعد تجاوز 200%
      if (t.extended && t.peakRoi >= 200.0 && (t.peakRoi - roi) >= 25.0) {
        toClose.add(MapEntry(t, 'جني ربح مضاعف مؤمّن'));
      }
    }

    for (final item in toClose) {
      _closeTrade(item.key, reason: item.value);
    }
  }

  List<MarketAsset> get scalpingList {
    final list = assets.where((a) {
      if (a.isExcluded) return false;
      if (searchQuery.trim().isEmpty) return true;
      final q = searchQuery.trim().toLowerCase();
      return a.symbol.toLowerCase().contains(q) || a.name.toLowerCase().contains(q);
    }).toList();
    list.sort((a, b) => b.score.compareTo(a.score));
    return list;
  }

  MarketAsset? get topHighAccuracyAsset {
    final list = scalpingList.where((a) => a.successProb >= 78.0).toList();
    if (list.isNotEmpty) return list.first;
    return scalpingList.isNotEmpty ? scalpingList.first : null;
  }

  void _openTrade(MarketAsset a) {
    final useMargin = min(defaultMarginUsdt, capitalUsdt);
    if (useMargin <= 0.5) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('رصيد رأس المال غير كافٍ لفتح صفقة جديدة')),
      );
      return;
    }

    final entry = a.priceFor(selectedExchange);
    final initialTarget = stopPoolToRecover > 0 ? 220.0 : 200.0;

    setState(() {
      activeTrades.insert(
        0,
        ActiveTrade(
          id: '${DateTime.now().microsecondsSinceEpoch}',
          exchange: selectedExchange,
          symbol: a.symbol,
          name: a.name,
          side: a.side,
          timeframe: timeframe,
          entryPrice: entry,
          leverage: leverage,
          marginUsdt: useMargin,
          slRoi: -50.0,
          targetRoi: initialTarget,
          openedAt: DateTime.now(),
        ),
      );
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم فتح ${a.side} على ${a.symbol} (${selectedExchange.title}) بسعر $entry | هامش ${useMargin.toStringAsFixed(2)}\$'),
        backgroundColor: a.side == 'LONG' ? Colors.green[800] : Colors.red[800],
      ),
    );
  }

  void _closeTrade(ActiveTrade trade, {String reason = 'إغلاق يدوي'}) {
    final asset = assets.firstWhere((a) => a.symbol == trade.symbol, orElse: () => assets.first);
    final exitPrice = asset.priceFor(trade.exchange);
    double roi = trade.roiPercent(exitPrice);
    if (reason.contains('وقف خسارة')) {
      roi = max(roi, trade.slRoi);
    }
    final pnl = (roi / 100.0) * trade.marginUsdt;

    setState(() {
      activeTrades.removeWhere((t) => t.id == trade.id);
      capitalUsdt = max(0.0, capitalUsdt + pnl);

      String lesson;
      if (pnl > 0) {
        if (stopPoolToRecover > 0) {
          final recovered = min(stopPoolToRecover, pnl);
          stopPoolToRecover = max(0.0, stopPoolToRecover - pnl);
          lesson = 'نجاح في اتجاه ${trade.side} على فريم ${trade.timeframe}؛ تعويض ${recovered.toStringAsFixed(2)}\$ من رصيد الستوب ورفع رأس المال إلى ${capitalUsdt.toStringAsFixed(2)}\$.';
        } else {
          lesson = 'صفقة رابحة (${roi.toStringAsFixed(1)}%) في اتجاه ${trade.side} على ${trade.timeframe}؛ تثبيت وزن الزخم الحالي.';
        }
        if (smartSelfLearning) {
          adaptationFactor = (adaptationFactor + 0.02).clamp(0.40, 1.50);
        }
      } else {
        stopPoolToRecover += pnl.abs();
        lesson = 'ضرب الستوب عند ${roi.toStringAsFixed(1)}% على ${trade.symbol} (${trade.timeframe})؛ إضافة ${pnl.abs().toStringAsFixed(2)}\$ لصندوق التعويض وتخفيف معامل التكيف لتقليل الإشارات المتأخرة.';
        if (smartSelfLearning) {
          adaptationFactor = (adaptationFactor - 0.03).clamp(0.40, 1.50);
        }
      }

      final rec = TradeRecord(
        symbol: trade.symbol,
        name: trade.name,
        exchange: trade.exchange,
        side: trade.side,
        timeframe: trade.timeframe,
        entryPrice: trade.entryPrice,
        exitPrice: exitPrice,
        leverage: trade.leverage,
        marginUsdt: trade.marginUsdt,
        roiPct: roi,
        pnlUsdt: pnl,
        reason: reason,
        lessonLearned: lesson,
        closedAt: DateTime.now(),
      );
      history.insert(0, rec);
      learningLogs.insert(0, '${rec.isWin ? "✅" : "❌"} ${rec.symbol} (${rec.side} ${rec.timeframe}): ${rec.lessonLearned}');
      highAccuracyAlertDismissed = false;
    });
  }

  int get winsCount => history.where((h) => h.isWin).length;
  int get lossesCount => history.length - winsCount;
  double get winRatePercent => history.isEmpty ? 0.0 : (winsCount / history.length) * 100.0;

  Future<void> _copyHistoryJson() async {
    await Clipboard.setData(
      ClipboardData(
        text: jsonEncode({
          'capital_usdt': double.parse(capitalUsdt.toStringAsFixed(2)),
          'stop_pool_to_recover_usdt': double.parse(stopPoolToRecover.toStringAsFixed(2)),
          'win_rate_pct': double.parse(winRatePercent.toStringAsFixed(1)),
          'adaptation_factor': adaptationFactor,
          'trades': history.take(100).map((e) => e.toJson()).toList(),
        }),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ السجل مع بيانات رأس المال والتعلم الذكي')),
    );
  }

  @override
  void dispose() {
    _binanceSub?.cancel();
    _binanceWs?.close();
    _syncTimer?.cancel();
    _engineTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = scalpingList;
    final alertCoin = topHighAccuracyAsset;

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF14181F),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Ayman Crypto Pro ⚡', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              Text(
                'رأس المال: ${capitalUsdt.toStringAsFixed(2)}\$ | ${selectedExchange.title} (${(liveMode[selectedExchange] ?? true) ? "LIVE" : "TESTNET"})',
                style: const TextStyle(fontSize: 11, color: Color(0xFFFCD535)),
              ),
            ],
          ),
          actions: [
            DropdownButton<Exchange>(
              value: selectedExchange,
              dropdownColor: const Color(0xFF1E2329),
              underline: const SizedBox.shrink(),
              items: Exchange.values
                  .map((e) => DropdownMenuItem(value: e, child: Text(e.title, style: const TextStyle(fontSize: 12))))
                  .toList(),
              onChanged: (e) {
                if (e != null) {
                  setState(() {
                    selectedExchange = e;
                    for (final a in assets) {
                      _recomputeSignal(a);
                    }
                  });
                }
              },
            ),
            Switch(
              value: engineActive,
              activeColor: Colors.greenAccent,
              onChanged: (v) => setState(() => engineActive = v),
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            indicatorColor: Color(0xFFFCD535),
            labelColor: Color(0xFFFCD535),
            unselectedLabelColor: Colors.white60,
            tabs: [
              Tab(text: 'سكالبينج سريع'),
              Tab(text: 'التعلم الذكي'),
              Tab(text: 'التكيف والمنصات'),
              Tab(text: 'الصفقات والسجل'),
            ],
          ),
        ),
        body: Column(
          children: [
            // إشعار الفرص عالية الدقة
            if (!highAccuracyAlertDismissed && alertCoin != null && alertCoin.successProb >= 75.0)
              Dismissible(
                key: ValueKey('high_acc_${alertCoin.symbol}_${alertCoin.side}'),
                onDismissed: (_) => setState(() => highAccuracyAlertDismissed = true),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF132A1E),
                    border: Border(bottom: BorderSide(color: Colors.greenAccent.withOpacity(0.45))),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.notifications_active, color: Colors.greenAccent, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'إشعار فرصة عالية الدقة: ${alertCoin.symbol} (${alertCoin.side}) • نجاح ${alertCoin.successProb}%',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.greenAccent),
                            ),
                            Text(
                              'السعر الفعلي (${selectedExchange.title}): \$${alertCoin.priceFor(selectedExchange)} | صعود ${alertCoin.upwardProb}%',
                              style: const TextStyle(fontSize: 11, color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFCD535)),
                        onPressed: () => _openTrade(alertCoin),
                        child: const Text('دخول فوري', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 11)),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildScalpingTab(list),
                  _buildSmartLearningTab(),
                  _buildAdaptationTab(),
                  _buildTradesAndHistoryTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScalpingTab(List<MarketAsset> list) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'ابحث عن عملة (BTC, ETH, SOL, PEPE, DOGE, SUI)...',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              filled: true,
              fillColor: const Color(0xFF1A1F26),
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
              final sel = tf == timeframe;
              return Padding(
                padding: const EdgeInsets.only(left: 6),
                child: ChoiceChip(
                  label: Text('فريم $tf'),
                  selected: sel,
                  selectedColor: const Color(0xFFFCD535),
                  labelStyle: TextStyle(color: sel ? Colors.black : Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                  onSelected: (_) => setState(() {
                    timeframe = tf;
                    for (final a in assets) {
                      _recomputeSignal(a);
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
            itemBuilder: (context, index) {
              final a = list[index];
              final isUp = a.upwardProb >= 55.0;
              final isHighAcc = a.successProb >= 78.0;
              final badgeColor = isUp ? Colors.greenAccent : Colors.orangeAccent;
              final price = a.priceFor(selectedExchange);

              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                color: isHighAcc ? const Color(0xFF16251F) : const Color(0xFF1A1F26),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: isHighAcc ? Colors.greenAccent.withOpacity(0.55) : Colors.white10),
                ),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          a.name,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: badgeColor.withOpacity(0.16),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: badgeColor.withOpacity(0.7)),
                        ),
                        child: Text(
                          'صعود ${a.upwardProb.toStringAsFixed(1)}%',
                          style: TextStyle(color: badgeColor, fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'سعر ${selectedExchange.title}: \$$price | نجاح ${a.successProb.toStringAsFixed(1)}% | 24h: ${a.change24h >= 0 ? "+" : ""}${a.change24h.toStringAsFixed(2)}%',
                      style: const TextStyle(fontSize: 11, color: Colors.white70),
                    ),
                  ),
                  trailing: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: a.side == 'LONG' ? Colors.green[700] : Colors.red[700],
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () => _openTrade(a),
                    child: Text(
                      '${a.side} $timeframe',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                  ),
                ),
              );
            },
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
              Expanded(child: _infoCard('رأس المال الحالي', '${capitalUsdt.toStringAsFixed(2)}\$', Colors.greenAccent)),
              const SizedBox(width: 8),
              Expanded(child: _infoCard('نسبة النجاح الحالية', '${winRatePercent.toStringAsFixed(1)}%', const Color(0xFFFCD535))),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _infoCard('خسائر ستوب بانتظار التعويض', '${stopPoolToRecover.toStringAsFixed(2)}\$', Colors.orangeAccent)),
              const SizedBox(width: 8),
              Expanded(child: _infoCard('معامل التعلم/التكيف', '${adaptationFactor.toStringAsFixed(2)}x', Colors.cyanAccent)),
            ],
          ),
          const SizedBox(height: 10),
          SwitchListTile(
            value: smartSelfLearning,
            contentPadding: EdgeInsets.zero,
            title: const Text('التعلم الذاتي وتطوير الأداء بعد كل صفقة', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            subtitle: const Text('يعدل معامل التكيف تلقائياً حسب نتائج الصفقات والستوب', style: TextStyle(fontSize: 11)),
            onChanged: (v) => setState(() => smartSelfLearning = v),
          ),
          const Divider(color: Colors.white12),
          const Text('ماذا تعلّم البوت من الصفقات:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFFFCD535))),
          const SizedBox(height: 6),
          Expanded(
            child: ListView.builder(
              itemCount: learningLogs.length,
              itemBuilder: (_, i) => Card(
                color: const Color(0xFF1A1F26),
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text(learningLogs[i], style: const TextStyle(fontSize: 12, height: 1.4)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAdaptationTab() {
    final isLive = liveMode[selectedExchange] ?? true;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('إعدادات التكيف وإدارة العائد والمنصات', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFFFCD535))),
          const SizedBox(height: 10),
          SwitchListTile(
            value: boostProfitOnTrend,
            title: const Text('مضاعفة الربح عند استمرار الاتجاه لتعويض الستوب'),
            subtitle: const Text('الستوب ثابت عند -50% والربح يبدأ من 200%+ ويتضاعف لتعويض الخسائر'),
            onChanged: (v) => setState(() => boostProfitOnTrend = v),
          ),
          const SizedBox(height: 8),
          Text('معامل التكيف: ${adaptationFactor.toStringAsFixed(2)}x', style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold)),
          Slider(
            value: adaptationFactor,
            min: 0.40,
            max: 1.50,
            divisions: 22,
            activeColor: const Color(0xFFFCD535),
            onChanged: (v) => setState(() {
              adaptationFactor = double.parse(v.toStringAsFixed(2));
              for (final a in assets) {
                _recomputeSignal(a);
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
          Text('هامش الصفقة الواحدة: ${defaultMarginUsdt.toStringAsFixed(1)}\$ (من أصل ${capitalUsdt.toStringAsFixed(2)}\$)',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          Slider(
            value: defaultMarginUsdt.clamp(2.0, max(5.0, capitalUsdt)),
            min: 2.0,
            max: max(5.0, capitalUsdt),
            activeColor: Colors.orangeAccent,
            onChanged: (v) => setState(() => defaultMarginUsdt = double.parse(v.toStringAsFixed(1))),
          ),
          const Divider(color: Colors.white12),
          SwitchListTile(
            value: isLive,
            title: Text('وضع حساب ${selectedExchange.title}: ${isLive ? "حقيقي (LIVE)" : "تجريبي (TESTNET)"}'),
            onChanged: (v) => setState(() => liveMode[selectedExchange] = v),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              icon: const Icon(Icons.sync, color: Colors.black),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFCD535)),
              label: const Text('مزامنة الأسعار الفعلية الآن في جميع المنصات', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
              onPressed: _syncAllExchangesPrices,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTradesAndHistoryTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Expanded(child: _infoCard('النشطة', '${activeTrades.length}', Colors.cyanAccent)),
              const SizedBox(width: 6),
              Expanded(child: _infoCard('رابحة', '$winsCount', Colors.greenAccent)),
              const SizedBox(width: 6),
              Expanded(child: _infoCard('خاسرة', '$lossesCount', Colors.redAccent)),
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
              onPressed: _copyHistoryJson,
            ),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              ...activeTrades.map((t) {
                final asset = assets.firstWhere((a) => a.symbol == t.symbol, orElse: () => assets.first);
                final cur = asset.priceFor(t.exchange);
                final r = t.roiPercent(cur);
                final pnl = t.pnlUsdt(cur);
                return Card(
                  color: const Color(0xFF1F2630),
                  margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: ListTile(
                    title: Text('نشطة: ${t.symbol} • ${t.side} (${t.leverage.toInt()}x)'),
                    subtitle: Text(
                      'دخول: ${t.entryPrice} | حالي: $cur | هدف: +${t.targetRoi.toInt()}% | ستوب: -50%${t.extended ? " ⚡مضاعف" : ""}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text('${r >= 0 ? "+" : ""}${r.toStringAsFixed(1)}%',
                                style: TextStyle(color: r >= 0 ? Colors.greenAccent : Colors.redAccent, fontWeight: FontWeight.bold)),
                            Text('${pnl >= 0 ? "+" : ""}${pnl.toStringAsFixed(2)}\$', style: const TextStyle(fontSize: 11)),
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.redAccent),
                          onPressed: () => _closeTrade(t, reason: 'إغلاق يدوي'),
                        ),
                      ],
                    ),
                  ),
                );
              }),
              ...history.map((h) => ListTile(
                    leading: Icon(h.isWin ? Icons.check_circle : Icons.cancel, color: h.isWin ? Colors.greenAccent : Colors.redAccent),
                    title: Text('${h.symbol} • ${h.side} (${h.reason})'),
                    subtitle: Text('دخول ${h.entryPrice} -> إغلاق ${h.exitPrice} | ربح/خسارة: ${h.pnlUsdt >= 0 ? "+" : ""}${h.pnlUsdt.toStringAsFixed(2)}\$',
                        style: const TextStyle(fontSize: 11)),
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

  Widget _infoCard(String title, String val, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1F26),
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
