ALTER TABLE public.wedding_orders DROP CONSTRAINT IF EXISTS wedding_orders_amount_paise_check;
ALTER TABLE public.wedding_orders ADD CONSTRAINT wedding_orders_amount_paise_check CHECK (amount_paise = 29900);
ALTER TABLE public.wedding_orders ALTER COLUMN amount_paise SET DEFAULT 29900;

ALTER TABLE public.payment_transactions DROP CONSTRAINT IF EXISTS payment_transactions_amount_paise_check;
ALTER TABLE public.payment_transactions ADD CONSTRAINT payment_transactions_amount_paise_check CHECK (amount_paise = 29900);
ALTER TABLE public.payment_transactions ALTER COLUMN amount_paise SET DEFAULT 29900;
