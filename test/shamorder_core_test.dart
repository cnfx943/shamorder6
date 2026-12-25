import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:shamorder/data/damascus_data.dart';
import 'package:shamorder/models/models.dart';
import 'package:shamorder/services/app_state.dart';
import 'package:shamorder/services/delivery_calculator.dart';
import 'package:shamorder/services/phone_utils.dart';

void main() {
  group('PhoneUtils', () {
    test('validates and normalizes Syrian phone numbers', () {
      expect(PhoneUtils.validateSyrianPhone('0944112233'), isNull);
      expect(PhoneUtils.validateSyrianPhone('944112233'), isNull);
      expect(PhoneUtils.validateSyrianPhone('+963944112233'), isNull);
      expect(PhoneUtils.validateSyrianPhone('0811223344'), isNotNull);

      expect(PhoneUtils.normalizeSyrianPhone('0944112233'), '+963944112233');
      expect(PhoneUtils.normalizeSyrianPhone('944112233'), '+963944112233');
      expect(PhoneUtils.maskPhone('+963944112233'), '+96394••••33');
    });
  });

  group('DeliveryCalculator & Zones', () {
    test('finds covered Damascus zone and rejects distant point', () {
      final calc = DeliveryCalculator();
      expect(
        calc.isWithinCoverage(const LatLng(33.5130, 36.2920), damascusZones),
        isTrue,
      );
      expect(
        calc.findZone(const LatLng(33.5018, 36.2550), damascusZones)?.id,
        'mezzeh',
      );
      expect(
        calc.isWithinCoverage(const LatLng(35.0, 37.0), damascusZones),
        isFalse,
      );
    });
  });

  group('Order Lifecycle & RBAC Security', () {
    test('blocks duplicate ShamCash payment reference', () {
      final state = AppState(useLocalDemo: true);
      final rest = state.restaurants.first;

      final duplicate = ActiveOrder(
        id: state.nextOrderId(),
        clientRequestId: 'req-unique-1',
        customerName: 'عميل تجريبي',
        customerPhone: '+963944000001',
        restaurant: rest,
        customerLocation: const LatLng(33.5130, 36.2920),
        customerLabel: 'مركز دمشق',
        itemsSummary: '1× وجبة',
        subtotal: 48000,
        deliveryFee: 5000,
        total: 53000,
        distanceKm: 1.0,
        paymentMethod: PaymentMethod.shamCash,
        paymentStatus: PaymentStatus.pendingVerification,
        paymentRef: '704182365', // exists in demo order #SH-2041
        remainingSeconds: 900,
        status: OrderStatus.pendingPayment,
      );
      expect(state.addOrder(duplicate), isFalse);
    });

    test('runs full order lifecycle and blocks invalid transitions', () {
      final state = AppState(useLocalDemo: true);
      final e1 = state.employees[0];
      final order = state.orders.firstWhere((o) => o.id == '#SH-2041');

      // Unauthorized customer cannot verify ShamCash payment
      expect(
        state.verifyShamCashPayment(
          orderId: order.id,
          approved: true,
          actorRole: UserRole.customer,
        ),
        isFalse,
      );

      // Accountant approves ShamCash -> pendingStore
      expect(
        state.verifyShamCashPayment(
          orderId: order.id,
          approved: true,
          actorRole: UserRole.accountant,
        ),
        isTrue,
      );
      expect(order.status, OrderStatus.pendingStore);

      // Courier cannot claim before store marks ready
      expect(state.claimOrder(order.id, e1), isFalse);

      // Customer cannot accept order on behalf of store
      expect(
        state.storeRespondOrder(
          orderId: order.id,
          accept: true,
          prepMinutes: 25,
          actorRole: UserRole.customer,
        ),
        isFalse,
      );

      // Store accepts -> preparing
      expect(
        state.storeRespondOrder(
          orderId: order.id,
          accept: true,
          prepMinutes: 25,
          actorRole: UserRole.storeOwner,
        ),
        isTrue,
      );
      expect(order.status, OrderStatus.preparing);

      // Customer can no longer cancel during preparing
      expect(state.cancelOrderByCustomer(order.id), isFalse);

      // Store marks ready -> readyForPickup
      expect(
        state.storeMarkReady(order.id, actorRole: UserRole.storeOwner),
        isTrue,
      );
      expect(order.status, OrderStatus.readyForPickup);

      // Courier claims -> onTheWay, then delivers -> delivered
      expect(state.claimOrder(order.id, e1), isTrue);
      expect(state.completeDelivery(order.id, e1.id), isTrue);
      expect(order.status, OrderStatus.delivered);

      // Terminal order cannot transition again
      expect(
        state.storeMarkReady(order.id, actorRole: UserRole.admin),
        isFalse,
      );
    });

    test('enforces single-courier lock, COD custody, commission & store net', () {
      final state = AppState(useLocalDemo: true);
      final e1 = state.employees[0];
      final e2 = state.employees[1];
      final order = state.orders.firstWhere((o) => o.id == '#SH-2042');
      final initialDue = e1.cashDueSyp;
      final initialStorePayable = order.restaurant.payableBalanceSyp;

      expect(state.claimOrder(order.id, e1), isTrue);
      expect(state.claimOrder(order.id, e2), isFalse);
      expect(state.completeDelivery(order.id, e2.id), isFalse);
      expect(state.completeDelivery(order.id, e1.id), isTrue);

      final expectedComm =
          (order.subtotal * order.restaurant.commissionRate).round();
      final expectedNet = order.subtotal - expectedComm;

      expect(e1.cashDueSyp, initialDue + order.total);
      expect(order.commissionSyp, expectedComm);
      expect(order.storeNetSyp, expectedNet);
      expect(
        order.restaurant.payableBalanceSyp,
        initialStorePayable + expectedNet,
      );
      expect(
        state.ledger.any(
          (l) =>
              l.orderId == order.id && l.type == LedgerEntryType.codCollected,
        ),
        isTrue,
      );
      expect(
        state.ledger.any(
          (l) => l.orderId == order.id && l.type == LedgerEntryType.storeCredit,
        ),
        isTrue,
      );
      expect(
        state.ledger.any(
          (l) => l.orderId == order.id && l.type == LedgerEntryType.commission,
        ),
        isTrue,
      );
    });

    test('enforces idempotency on top-up, cash settlement, and store settlement', () {
      final state = AppState(useLocalDemo: true);
      final e1 = state.employees[0]; // allowTopUp = true
      final e2 = state.employees[1]; // cashDueSyp = 107000

      // Unauthorized courier cannot top up own balance
      expect(
        state.addEmployeeBalance(
          e1.id,
          10000,
          idempotencyKey: 'idem-unauth-1',
          actorRole: UserRole.courier,
        ),
        isFalse,
      );

      // Idempotent top-up
      final balBefore = e1.balanceSyp;
      expect(
        state.addEmployeeBalance(
          e1.id,
          20000,
          idempotencyKey: 'idem-topup-1',
          actorRole: UserRole.admin,
        ),
        isTrue,
      );
      expect(
        state.addEmployeeBalance(
          e1.id,
          20000,
          idempotencyKey: 'idem-topup-1',
          actorRole: UserRole.admin,
        ),
        isFalse,
      );
      expect(e1.balanceSyp, balBefore + 20000);

      // Idempotent cash settlement
      final dueBefore = e2.cashDueSyp;
      expect(
        state.settleEmployeeCash(
          e2.id,
          amountSyp: 50000,
          receiptRef: 'REC-100',
          idempotencyKey: 'idem-cash-1',
          actorRole: UserRole.accountant,
        ),
        isTrue,
      );
      expect(
        state.settleEmployeeCash(
          e2.id,
          amountSyp: 50000,
          receiptRef: 'REC-100',
          idempotencyKey: 'idem-cash-1',
          actorRole: UserRole.accountant,
        ),
        isFalse,
      );
      expect(e2.cashDueSyp, dueBefore - 50000);

      // Idempotent store settlement
      final rest = state.restaurants.first;
      rest.payableBalanceSyp = 60000;
      expect(
        state.settleStoreBalance(
          rest.id,
          25000,
          receiptRef: 'ST-REC-1',
          idempotencyKey: 'idem-store-1',
          actorRole: UserRole.accountant,
        ),
        isTrue,
      );
      expect(
        state.settleStoreBalance(
          rest.id,
          25000,
          receiptRef: 'ST-REC-1',
          idempotencyKey: 'idem-store-1',
          actorRole: UserRole.accountant,
        ),
        isFalse,
      );
      expect(rest.payableBalanceSyp, 35000);
    });

    test('deleting an employee releases their active claimed orders', () {
      final state = AppState(useLocalDemo: true);
      final e1 = state.employees[0];
      final order = state.orders.firstWhere((o) => o.id == '#SH-2042');
      expect(state.claimOrder(order.id, e1), isTrue);

      state.deleteEmployee(e1.id);
      expect(order.claimedById, isNull);
      expect(order.status, OrderStatus.readyForPickup);
    });
  });
}
