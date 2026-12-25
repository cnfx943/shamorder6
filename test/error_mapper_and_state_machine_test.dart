import 'package:flutter_test/flutter_test.dart';
import 'package:shamorder/models/models.dart';
import 'package:shamorder/services/error_mapper.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('ErrorMapper v3.7 mappings', () {
    test('maps rate limit PostgrestException', () {
      const err = PostgrestException(
        message: 'Rate limit exceeded: please wait before placing another order',
      );
      expect(ErrorMapper.toArabicMessage(err), contains('الحد المسموح'));
    });

    test('maps duplicate settlement receipt_ref 23505', () {
      const err = PostgrestException(
        message: 'duplicate key value violates unique constraint "idx_fin_tx_unique_receipt_ref"',
        code: '23505',
      );
      expect(ErrorMapper.toArabicMessage(err), contains('إيصال التسوية'));
    });

    test('maps driver cash limit exceeded', () {
      const err = PostgrestException(
        message: 'COD cash limit exceeded; please settle cash before claiming',
      );
      expect(ErrorMapper.toArabicMessage(err), contains('سقف العهدة'));
    });

    test('maps driver active order limit reached', () {
      const err = PostgrestException(message: 'Driver active order limit reached');
      expect(ErrorMapper.toArabicMessage(err), contains('الحد الأقصى'));
    });

    test('maps offline driver claim rejection', () {
      const err = PostgrestException(
        message: 'Driver must be online to claim orders',
      );
      expect(ErrorMapper.toArabicMessage(err), contains('متصل'));
    });

    test('maps invalid order status transition', () {
      const err = PostgrestException(
        message: 'Invalid order status transition from delivered to preparing',
      );
      expect(ErrorMapper.toArabicMessage(err), contains('غير مسموح'));
    });

    test('maps Syria bounds rejection', () {
      const err = PostgrestException(
        message: 'Coordinates outside supported Syria bounds',
      );
      expect(ErrorMapper.toArabicMessage(err), contains('خارج مناطق تغطية'));
    });
  });

  group('OrderStatusX state machine matrix (T-16)', () {
    test('terminal statuses cannot transition anywhere', () {
      for (final terminal in [
        OrderStatus.delivered,
        OrderStatus.rejected,
        OrderStatus.cancelled,
      ]) {
        for (final target in OrderStatus.values) {
          expect(
            terminal.canTransitionTo(target),
            isFalse,
            reason: '$terminal should not transition to $target',
          );
        }
      }
    });

    test('customer cancel allowed strictly before preparing', () {
      expect(OrderStatus.pendingPayment.canCustomerCancel, isTrue);
      expect(OrderStatus.pendingStore.canCustomerCancel, isTrue);
      expect(OrderStatus.preparing.canCustomerCancel, isFalse);
      expect(OrderStatus.readyForPickup.canCustomerCancel, isFalse);
      expect(OrderStatus.onTheWay.canCustomerCancel, isFalse);
      expect(OrderStatus.delivered.canCustomerCancel, isFalse);
    });

    test('happy path transitions are permitted', () {
      expect(OrderStatus.pendingPayment.canTransitionTo(OrderStatus.pendingStore), isTrue);
      expect(OrderStatus.pendingStore.canTransitionTo(OrderStatus.preparing), isTrue);
      expect(OrderStatus.preparing.canTransitionTo(OrderStatus.readyForPickup), isTrue);
      expect(OrderStatus.readyForPickup.canTransitionTo(OrderStatus.onTheWay), isTrue);
      expect(OrderStatus.onTheWay.canTransitionTo(OrderStatus.delivered), isTrue);
    });
  });
}
