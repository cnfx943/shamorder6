import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../config/app_config.dart';
import '../services/error_mapper.dart';
import '../services/id_utils.dart';
import '../models/models.dart';
import '../services/app_state.dart';

class CartScreen extends StatefulWidget {
  final AppState appState;
  final String customerName;
  final String customerPhone;
  final LatLng customerLocation;
  final String customerLabel;
  final void Function(ActiveOrder) onOrderPlaced;

  const CartScreen({
    super.key,
    required this.appState,
    required this.customerName,
    required this.customerPhone,
    required this.customerLocation,
    required this.customerLabel,
    required this.onOrderPlaced,
  });

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  PaymentMethod _method = PaymentMethod.shamCash;
  final _txRefCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  String? _txError;
  bool _isSubmitting = false;

  @override
  void dispose() {
    _txRefCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _copyText(String text, String msg) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 1)),
    );
  }

  Future<void> _submitOrder(Restaurant rest, DeliveryMetrics m, int subtotal, int total) async {
    if (_isSubmitting) return;

    final inZone = widget.appState.calculator
        .isWithinCoverage(widget.customerLocation, widget.appState.zones);
    if (!inZone) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('موقع التوصيل خارج نطاق التغطية. يرجى العودة للخريطة وتحديد موقع داخل دمشق أو ريفها المغطى.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final ref = _txRefCtrl.text.trim().replaceAll(' ', '');
    if (_method == PaymentMethod.shamCash) {
      if (ref.length < 5 || !RegExp(r'^[0-9A-Za-z\-]+$').hasMatch(ref)) {
        setState(() => _txError = 'أدخل رقم عملية تحويل صحيح (5 خانات على الأقل)');
        return;
      }
      if (widget.appState.isPaymentRefUsed(ref)) {
        setState(() => _txError = 'رقم عملية التحويل مستخدم مسبقاً! يرجى التأكد من الرقم.');
        return;
      }
    }

    setState(() {
      _txError = null;
      _isSubmitting = true;
    });

    final lineItems = widget.appState.cart
        .map(
          (c) => OrderLineItem(
            menuItemId: c.item.id,
            nameSnapshot: c.item.name,
            unitPriceSnapshot: c.item.priceSyp,
            quantity: c.quantity,
          ),
        )
        .toList();

    final order = ActiveOrder(
      id: widget.appState.nextOrderId(),
      clientRequestId:
          'req_${DateTime.now().microsecondsSinceEpoch}_${widget.customerPhone.hashCode}',
      customerName: widget.customerName,
      customerPhone: widget.customerPhone,
      restaurant: rest,
      customerLocation: widget.customerLocation,
      customerLabel: widget.customerLabel,
      items: lineItems,
      itemsSummary:
          widget.appState.cart.map((c) => '${c.quantity}× ${c.item.name}').join('، '),
      customerNote: _noteCtrl.text.trim(),
      subtotal: subtotal,
      deliveryFee: m.feeSyp,
      total: total,
      distanceKm: m.distanceKm,
      paymentMethod: _method,
      paymentStatus: _method == PaymentMethod.shamCash
          ? PaymentStatus.pendingVerification
          : PaymentStatus.cashPending,
      paymentRef: _method == PaymentMethod.shamCash ? ref : '',
      remainingSeconds: m.etaMid * 60,
      status: _method == PaymentMethod.shamCash
          ? OrderStatus.pendingPayment
          : OrderStatus.pendingStore,
    );

    final hasBackend = widget.appState.repository != null;
    if (hasBackend) {
      try {
        final serverRes = await widget.appState.placeOrderRemote(
          clientRequestId: generateUuidV4(),
          storeId: rest.id,
          deliveryLat: widget.customerLocation.latitude,
          deliveryLng: widget.customerLocation.longitude,
          deliveryLabel: widget.customerLabel,
          customerNote: _noteCtrl.text.trim(),
          paymentMethod: _method,
          paymentRef: _method == PaymentMethod.shamCash ? ref : '',
          items: lineItems,
        );
        if (!mounted) return;
        final confirmedOrder = ActiveOrder(
          id: (serverRes['order_id'] as String?) ?? order.id,
          clientRequestId: order.clientRequestId,
          customerName: order.customerName,
          customerPhone: order.customerPhone,
          restaurant: order.restaurant,
          customerLocation: order.customerLocation,
          customerLabel: order.customerLabel,
          items: order.items,
          itemsSummary: order.itemsSummary,
          customerNote: order.customerNote,
          subtotal: (serverRes['subtotal_syp'] as num?)?.round() ?? order.subtotal,
          deliveryFee: (serverRes['delivery_fee_syp'] as num?)?.round() ?? order.deliveryFee,
          total: (serverRes['total_syp'] as num?)?.round() ?? order.total,
          distanceKm: order.distanceKm,
          paymentMethod: order.paymentMethod,
          paymentStatus: order.paymentStatus,
          paymentRef: order.paymentRef,
          remainingSeconds: order.remainingSeconds,
          status: serverRes['status'] == 'pending_payment'
              ? OrderStatus.pendingPayment
              : OrderStatus.pendingStore,
        );
        setState(() => _isSubmitting = false);
        widget.onOrderPlaced(confirmedOrder);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _isSubmitting = false;
          _txError = ErrorMapper.toArabicMessage(e);
        });
      }
      return;
    }

    if (kReleaseMode || !AppConfig.enableLocalDemo) {
      setState(() {
        _isSubmitting = false;
        _txError = 'الخادم (Supabase) غير متصل. لا يمكن إنشاء الطلب محلياً في الإنتاج.';
      });
      return;
    }

    final ok = widget.appState.addOrder(order);
    if (!ok) {
      setState(() {
        _isSubmitting = false;
        _txError = 'تعذّر إرسال الطلب التجريبي أو رقم الحوالة مكرر.';
      });
      return;
    }
    widget.appState.clearCart();
    setState(() => _isSubmitting = false);
    widget.onOrderPlaced(order);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        final cart = widget.appState.cart;
        if (cart.isEmpty) {
          return Scaffold(
            appBar: AppBar(title: const Text('السلة')),
            body: const Center(child: Text('السلة فارغة حالياً')),
          );
        }

        final rest = cart.first.restaurant;
        final m = widget.appState.calculator
            .calculate(rest, widget.customerLocation);
        final subtotal = widget.appState.cartSubtotal;
        final total = subtotal + m.feeSyp;
        final inZone = widget.appState.calculator
            .isWithinCoverage(widget.customerLocation, widget.appState.zones);

        return Scaffold(
          appBar: AppBar(title: const Text('السلة والدفع')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: ListTile(
                  title: Text(rest.name,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                      'العنوان: ${widget.customerLabel} • ${m.distanceKm} كم • ${m.etaMin}-${m.etaMax} د'),
                ),
              ),
              if (!inZone)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.red.shade200),
                  ),
                  child: const Text(
                    'تنبيه: العنوان المحدد خارج مناطق التغطية الـ 18.',
                    style: TextStyle(
                        color: Colors.red, fontWeight: FontWeight.bold),
                  ),
                ),
              const SizedBox(height: 8),
              ...cart.map(
                (c) => Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    title: Text(c.item.name,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${c.item.priceSyp} ل.س × ${c.quantity} = ${c.lineTotal} ل.س'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () async {
                            try {
                              await widget.appState.decrementCartItemRemote(rest, c.item);
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(ErrorMapper.toArabicMessage(e)), backgroundColor: Colors.red),
                              );
                            }
                          },
                        ),
                        Text('${c.quantity}',
                            style: const TextStyle(fontWeight: FontWeight.w900)),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline),
                          onPressed: () async {
                            try {
                              await widget.appState.addToCartRemote(rest, c.item);
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(ErrorMapper.toArabicMessage(e)), backgroundColor: Colors.red),
                              );
                            }
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.red),
                          onPressed: () async {
                            try {
                              await widget.appState.removeFromCartRemote(rest, c.item.id);
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(ErrorMapper.toArabicMessage(e)), backgroundColor: Colors.red),
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _noteCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'ملاحظات الزبون (اختياري)',
                  hintText: 'مثال: بدون مخلل، ثوم زيادة، الاتصال عند الوصول...',
                ),
              ),
              const SizedBox(height: 12),
              const Text('طريقة الدفع',
                  style: TextStyle(fontWeight: FontWeight.w900)),
              RadioGroup<PaymentMethod>(
                groupValue: _method,
                onChanged: (v) {
                  if (v != null) setState(() => _method = v);
                },
                child: Column(
                  children: [
                    const RadioListTile<PaymentMethod>(
                      value: PaymentMethod.shamCash,
                      title: Text('شام كاش (يتطلب مراجعة الحوالة)'),
                    ),
                    if (_method == PaymentMethod.shamCash)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF1E1B18), Color(0xFF33261F)],
                            begin: Alignment.topRight,
                            end: Alignment.bottomLeft,
                          ),
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.14),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.qr_code_2_rounded,
                                    color: Color(0xFFFF7A3D), size: 22),
                                SizedBox(width: 8),
                                Text(
                                  'الدفع عبر شام كاش',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            if (widget.appState.shamCashQrUrl.isNotEmpty) ...[
                              Center(
                                child: GestureDetector(
                                  onTap: () {
                                    showDialog<void>(
                                      context: context,
                                      builder: (ctx) => Dialog(
                                        child: Padding(
                                          padding: const EdgeInsets.all(14),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                                child: Image.network(
                                                  widget.appState.shamCashQrUrl,
                                                  fit: BoxFit.contain,
                                                  errorBuilder: (_, __, ___) =>
                                                      const Padding(
                                                    padding: EdgeInsets.all(24),
                                                    child: Text(
                                                        'تعذر تحميل صورة QR'),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 10),
                                              Text(
                                                widget.appState.shamCashHolder,
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.w900),
                                              ),
                                              if (widget.appState.shamCashCode
                                                  .isNotEmpty)
                                                Text(
                                                  widget.appState.shamCashCode,
                                                  textDirection:
                                                      TextDirection.ltr,
                                                  style: const TextStyle(
                                                      fontFamily: 'monospace'),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: Column(
                                      children: [
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          child: Image.network(
                                            widget.appState.shamCashQrUrl,
                                            width: 170,
                                            height: 170,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, __, ___) =>
                                                const SizedBox(
                                              width: 170,
                                              height: 120,
                                              child: Center(
                                                child: Text(
                                                  'تعذر عرض صورة QR',
                                                  textAlign: TextAlign.center,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        const Text(
                                          'اضغط على الرمز لتكبيره',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: Colors.black54,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],
                            Text(
                              widget.appState.shamCashHolder,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0xFFFFB296),
                                fontWeight: FontWeight.w900,
                                fontSize: 14.5,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      widget.appState.shamCashCode.isEmpty
                                          ? 'لم يضبط المدير الكود بعد'
                                          : widget.appState.shamCashCode,
                                      textDirection: TextDirection.ltr,
                                      style: const TextStyle(
                                        color: Color(0xFF6EE7B7),
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                  if (widget.appState.shamCashCode.isNotEmpty)
                                    TextButton.icon(
                                      onPressed: () => _copyText(
                                        widget.appState.shamCashCode,
                                        'تم نسخ حساب شام كاش',
                                      ),
                                      icon: const Icon(Icons.copy_rounded,
                                          size: 16, color: Colors.white),
                                      label: const Text('نسخ',
                                          style:
                                              TextStyle(color: Colors.white)),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('المبلغ المطلوب: $total ل.س',
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w900)),
                                TextButton.icon(
                                  onPressed: () =>
                                      _copyText('$total', 'تم نسخ المبلغ'),
                                  icon: const Icon(Icons.copy_rounded,
                                      size: 16, color: Color(0xFFFFB296)),
                                  label: const Text('نسخ المبلغ',
                                      style:
                                          TextStyle(color: Color(0xFFFFB296))),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _txRefCtrl,
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: Colors.white.withOpacity(0.08),
                                labelText:
                                    'رقم عملية التحويل (5 خانات على الأقل)',
                                labelStyle:
                                    const TextStyle(color: Colors.white70),
                                errorText: _txError,
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide:
                                      const BorderSide(color: Colors.white24),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(
                                      color: Color(0xFFFF7A3D)),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'سيبقى الطلب بحالة "بانتظار تأكيد الدفع" حتى تتم مطابقة الحوالة.',
                              style: TextStyle(
                                  color: Colors.white60, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                    const RadioListTile<PaymentMethod>(
                      value: PaymentMethod.cashOnDelivery,
                      title: Text('الدفع نقداً عند الاستلام'),
                    ),
                  ],
                ),
              ),
              const Divider(),
              ListTile(
                  title: const Text('مجموع الطلب'),
                  trailing: Text('$subtotal ل.س')),
              ListTile(
                  title: const Text('رسوم التوصيل'),
                  trailing: Text('${m.feeSyp} ل.س')),
              ListTile(
                title: const Text('الإجمالي النهائي',
                    style: TextStyle(fontWeight: FontWeight.w900)),
                trailing: Text(
                  '$total ل.س',
                  style: const TextStyle(
                      fontWeight: FontWeight.w900, color: Color(0xFFFF5A1F)),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _isSubmitting
                    ? null
                    : () => _submitOrder(rest, m, subtotal, total),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    _isSubmitting
                        ? 'جارٍ تأكيد الطلب...'
                        : 'تأكيد الطلب وبدء التتبع',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
