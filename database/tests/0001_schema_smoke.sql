\set ON_ERROR_STOP on

-- Integration smoke test for migration 0001.
-- This runs only against the disposable PostgreSQL service in GitHub Actions.
DO $$
DECLARE
  v_sender_id UUID := gen_random_uuid();
  v_recipient_id UUID := gen_random_uuid();
  v_sender_wallet UUID;
  v_recipient_wallet UUID;
  v_chat_id UUID := gen_random_uuid();
  v_message_id UUID := gen_random_uuid();
  v_transaction_id UUID;
  v_bad_transaction_id UUID;
  v_sender_balance BIGINT;
  v_recipient_balance BIGINT;
  v_error_message TEXT;
  v_entry_count INTEGER;
  v_entry_total NUMERIC;
BEGIN
  INSERT INTO public.profiles (id, username, display_name)
  VALUES
    (v_sender_id, 'ci_sender_0001', 'CI Sender'),
    (v_recipient_id, 'ci_recipient_0001', 'CI Recipient');

  SELECT id INTO v_sender_wallet
  FROM public.wallets
  WHERE owner_user_id = v_sender_id AND currency_code = 'LUNARA';

  SELECT id INTO v_recipient_wallet
  FROM public.wallets
  WHERE owner_user_id = v_recipient_id AND currency_code = 'LUNARA';

  IF v_sender_wallet IS NULL OR v_recipient_wallet IS NULL THEN
    RAISE EXCEPTION 'Profile creation did not provision both LUNARA wallets';
  END IF;

  INSERT INTO public.chats (id, kind, created_by)
  VALUES (v_chat_id, 'direct', v_sender_id);

  INSERT INTO public.chat_members (chat_id, user_id, role, membership_state, joined_at)
  VALUES
    (v_chat_id, v_sender_id, 'owner', 'active', now()),
    (v_chat_id, v_recipient_id, 'member', 'active', now());

  INSERT INTO public.messages (id, chat_id, sender_id, body)
  VALUES (v_message_id, v_chat_id, v_sender_id, 'PostgreSQL migration smoke test');

  INSERT INTO public.message_receipts (message_id, user_id, delivered_at, read_at)
  VALUES (v_message_id, v_recipient_id, now(), now());

  -- Seed a disposable test balance. Production code must create all balance
  -- changes through wallet_transactions and wallet_entries only.
  UPDATE public.wallets
  SET balance_units = 1000
  WHERE id = v_sender_wallet;

  INSERT INTO public.wallet_transactions (
    idempotency_key, transaction_type, created_by, description
  )
  VALUES ('ci-transfer-0001', 'transfer', v_sender_id, 'CI ledger smoke test')
  RETURNING id INTO v_transaction_id;

  INSERT INTO public.wallet_entries (transaction_id, wallet_id, amount_units)
  VALUES
    (v_transaction_id, v_sender_wallet, -250),
    (v_transaction_id, v_recipient_wallet, 250);

  SELECT balance_units INTO v_sender_balance
  FROM public.wallets WHERE id = v_sender_wallet;

  SELECT balance_units INTO v_recipient_balance
  FROM public.wallets WHERE id = v_recipient_wallet;

  IF v_sender_balance <> 750 OR v_recipient_balance <> 250 THEN
    RAISE EXCEPTION 'Wallet balances are wrong after transfer: sender %, recipient %',
      v_sender_balance, v_recipient_balance;
  END IF;

  SELECT count(*), COALESCE(sum(amount_units), 0)
  INTO v_entry_count, v_entry_total
  FROM public.wallet_entries
  WHERE transaction_id = v_transaction_id;

  IF v_entry_count <> 2 OR v_entry_total <> 0 THEN
    RAISE EXCEPTION 'Ledger transfer is not balanced: entries %, sum %',
      v_entry_count, v_entry_total;
  END IF;

  -- Ledger rows must be immutable.
  BEGIN
    UPDATE public.wallet_transactions
    SET description = 'tampered'
    WHERE id = v_transaction_id;

    RAISE EXCEPTION 'Append-only trigger did not reject a ledger update';
  EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS v_error_message = MESSAGE_TEXT;
    IF v_error_message NOT LIKE 'LUNARA ledger records are append-only%' THEN
      RAISE;
    END IF;
  END;

  -- An insufficient-balance entry must fail and roll back its whole operation.
  BEGIN
    INSERT INTO public.wallet_transactions (
      idempotency_key, transaction_type, created_by, description
    )
    VALUES ('ci-transfer-negative-0001', 'transfer', v_sender_id, 'Must fail')
    RETURNING id INTO v_bad_transaction_id;

    INSERT INTO public.wallet_entries (transaction_id, wallet_id, amount_units)
    VALUES (v_bad_transaction_id, v_sender_wallet, -1000);

    INSERT INTO public.wallet_entries (transaction_id, wallet_id, amount_units)
    VALUES (v_bad_transaction_id, v_recipient_wallet, 1000);

    RAISE EXCEPTION 'Negative wallet balance was accepted';
  EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS v_error_message = MESSAGE_TEXT;
    IF v_error_message NOT LIKE 'Insufficient LUNARA balance%' THEN
      RAISE;
    END IF;
  END;

  -- Usernames are unique without regard to letter case.
  BEGIN
    INSERT INTO public.profiles (id, username, display_name)
    VALUES (gen_random_uuid(), 'CI_SENDER_0001', 'Duplicate username');

    RAISE EXCEPTION 'Case-insensitive username uniqueness was not enforced';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;

  -- Group and channel titles must not be null or blank.
  BEGIN
    INSERT INTO public.chats (kind, title, created_by)
    VALUES ('group', NULL, v_sender_id);

    RAISE EXCEPTION 'Group without a title was accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
END;
$$;
