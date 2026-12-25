# Supabase Edge Functions (Pending External Provider Decisions)

No fake external API calls or hardcoded credentials are placed here. Implement these two functions once the real providers are confirmed:

1. **`auth_send_otp`**:
   - Integrates with the chosen Syrian SMS/OTP provider (Syriatel / MTN aggregator or approved alternative).
   - Must enforce rate limiting (max 3 requests per 15 minutes per `+9639XXXXXXXX` phone number).
   - Store provider API keys strictly in Supabase Secrets (`supabase secrets set`), never in Flutter.

2. **`notify_push`**:
   - Triggered by `order_events` inserts to send FCM push notifications to the store owner, online couriers (on `ready_for_pickup`), and customer.
   - Store Firebase service account credentials strictly in Supabase Secrets.
