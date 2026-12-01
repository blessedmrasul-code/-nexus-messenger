-- Nexus Messenger
-- Migration 0001: initial relational foundation
-- PostgreSQL 13+ (also suitable for a Supabase PostgreSQL database).
-- Apply to a disposable development database before any shared environment.

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Keep updated_at consistent without relying on every client to set it.
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- Accounts, profile, preferences, and privacy
-- ---------------------------------------------------------------------------

CREATE TABLE public.profiles (
  id                UUID PRIMARY KEY,
  username          VARCHAR(32) NOT NULL,
  display_name      VARCHAR(64) NOT NULL,
  about             VARCHAR(500),
  avatar_storage_key TEXT,
  account_status    TEXT NOT NULL DEFAULT 'active'
                    CHECK (account_status IN ('active', 'limited', 'suspended', 'deleted')),
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT profiles_username_format
    CHECK (username ~ '^[A-Za-z0-9_]{3,32}$'),
  CONSTRAINT profiles_display_name_not_blank
    CHECK (length(trim(display_name)) > 0)
);

CREATE UNIQUE INDEX profiles_username_lower_uq
  ON public.profiles (lower(username));

CREATE TRIGGER profiles_set_updated_at
BEFORE UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.user_settings (
  user_id                 UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  theme                   TEXT NOT NULL DEFAULT 'system'
                          CHECK (theme IN ('system', 'light', 'dark', 'custom')),
  language                VARCHAR(16) NOT NULL DEFAULT 'ru',
  font_scale              NUMERIC(3,2) NOT NULL DEFAULT 1.00
                          CHECK (font_scale BETWEEN 0.80 AND 1.50),
  animations_enabled      BOOLEAN NOT NULL DEFAULT true,
  message_preview_enabled BOOLEAN NOT NULL DEFAULT true,
  notification_settings   JSONB NOT NULL DEFAULT '{}'::jsonb
                          CHECK (jsonb_typeof(notification_settings) = 'object'),
  created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at              TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TRIGGER user_settings_set_updated_at
BEFORE UPDATE ON public.user_settings
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.user_privacy_settings (
  user_id                 UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  phone_visibility        TEXT NOT NULL DEFAULT 'contacts'
                          CHECK (phone_visibility IN ('everyone', 'contacts', 'nobody')),
  last_seen_visibility    TEXT NOT NULL DEFAULT 'contacts'
                          CHECK (last_seen_visibility IN ('everyone', 'contacts', 'nobody')),
  avatar_visibility       TEXT NOT NULL DEFAULT 'everyone'
                          CHECK (avatar_visibility IN ('everyone', 'contacts', 'nobody')),
  profile_visibility     TEXT NOT NULL DEFAULT 'everyone'
                          CHECK (profile_visibility IN ('everyone', 'contacts', 'nobody')),
  story_visibility        TEXT NOT NULL DEFAULT 'contacts'
                          CHECK (story_visibility IN ('everyone', 'contacts', 'nobody')),
  group_invite_visibility TEXT NOT NULL DEFAULT 'everyone'
                          CHECK (group_invite_visibility IN ('everyone', 'contacts', 'nobody')),
  read_receipts_enabled   BOOLEAN NOT NULL DEFAULT true,
  created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at              TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TRIGGER user_privacy_settings_set_updated_at
BEFORE UPDATE ON public.user_privacy_settings
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.contacts (
  user_id         UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  contact_user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  custom_name     VARCHAR(64),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, contact_user_id),
  CHECK (user_id <> contact_user_id)
);

CREATE INDEX contacts_contact_user_idx ON public.contacts(contact_user_id);

CREATE TABLE public.blocked_users (
  blocker_user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  blocked_user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_user_id, blocked_user_id),
  CHECK (blocker_user_id <> blocked_user_id)
);

-- ---------------------------------------------------------------------------
-- Conversations: direct chats, groups, and channels share one chat model
-- ---------------------------------------------------------------------------

CREATE TABLE public.chats (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  kind         TEXT NOT NULL CHECK (kind IN ('direct', 'group', 'channel')),
  title        VARCHAR(128),
  description  VARCHAR(1000),
  username     VARCHAR(32),
  is_public    BOOLEAN NOT NULL DEFAULT false,
  created_by   UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (
    (kind = 'direct' AND title IS NULL AND username IS NULL AND is_public = false)
    OR
    (kind IN ('group', 'channel'))
  ),
  CHECK (kind = 'direct' OR length(trim(title)) > 0),
  CHECK (username IS NULL OR username ~ '^[A-Za-z0-9_]{3,32}
);

CREATE UNIQUE INDEX chats_username_lower_uq
  ON public.chats(lower(username))
  WHERE username IS NOT NULL;

CREATE INDEX chats_kind_created_at_idx ON public.chats(kind, created_at DESC);

CREATE TRIGGER chats_set_updated_at
BEFORE UPDATE ON public.chats
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.chat_members (
  chat_id          UUID NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  user_id          UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  role             TEXT NOT NULL DEFAULT 'member'
                   CHECK (role IN ('owner', 'admin', 'moderator', 'member')),
  membership_state TEXT NOT NULL DEFAULT 'active'
                   CHECK (membership_state IN ('active', 'left', 'banned', 'invited')),
  can_read_history BOOLEAN NOT NULL DEFAULT true,
  joined_at        TIMESTAMPTZ,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (chat_id, user_id)
);

CREATE INDEX chat_members_user_state_idx
  ON public.chat_members(user_id, membership_state, created_at DESC);

CREATE INDEX chat_members_chat_role_idx
  ON public.chat_members(chat_id, role);

-- ---------------------------------------------------------------------------
-- Messages, media metadata, delivery/read state, reactions, and pins
-- ---------------------------------------------------------------------------

CREATE TABLE public.messages (
  id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  chat_id               UUID NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  sender_id             UUID REFERENCES public.profiles(id) ON DELETE RESTRICT,
  reply_to_message_id   UUID REFERENCES public.messages(id) ON DELETE SET NULL,
  message_type          TEXT NOT NULL DEFAULT 'text'
                        CHECK (message_type IN ('text', 'media', 'voice', 'video_note', 'file', 'system')),
  body                  TEXT,
  forwarded_from_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  forwarded_from_chat_id UUID REFERENCES public.chats(id) ON DELETE SET NULL,
  edited_at             TIMESTAMPTZ,
  deleted_at            TIMESTAMPTZ,
  created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (
    (message_type = 'system' AND sender_id IS NULL)
    OR
    (message_type <> 'system' AND sender_id IS NOT NULL)
  ),
  CHECK (body IS NULL OR length(body) <= 50000)
);

CREATE INDEX messages_chat_timeline_idx
  ON public.messages(chat_id, created_at DESC, id DESC);

CREATE INDEX messages_sender_timeline_idx
  ON public.messages(sender_id, created_at DESC);

CREATE INDEX messages_reply_idx
  ON public.messages(reply_to_message_id)
  WHERE reply_to_message_id IS NOT NULL;

CREATE TRIGGER messages_set_updated_at
BEFORE UPDATE ON public.messages
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.message_attachments (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  message_id         UUID NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  storage_key        TEXT NOT NULL UNIQUE,
  original_file_name VARCHAR(255),
  mime_type          VARCHAR(127) NOT NULL,
  byte_size          BIGINT NOT NULL CHECK (byte_size >= 0),
  width              INTEGER CHECK (width IS NULL OR width > 0),
  height             INTEGER CHECK (height IS NULL OR height > 0),
  duration_ms        INTEGER CHECK (duration_ms IS NULL OR duration_ms >= 0),
  created_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX message_attachments_message_idx
  ON public.message_attachments(message_id);

CREATE TABLE public.message_receipts (
  message_id   UUID NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  user_id      UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  delivered_at TIMESTAMPTZ,
  read_at      TIMESTAMPTZ,
  PRIMARY KEY (message_id, user_id),
  CHECK (read_at IS NULL OR delivered_at IS NOT NULL)
);

CREATE INDEX message_receipts_user_unread_idx
  ON public.message_receipts(user_id, read_at)
  WHERE read_at IS NULL;

CREATE TABLE public.message_reactions (
  message_id UUID NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  reaction   VARCHAR(16) NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (message_id, user_id, reaction)
);

CREATE INDEX message_reactions_message_idx
  ON public.message_reactions(message_id);

CREATE TABLE public.chat_pins (
  chat_id    UUID NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  message_id UUID NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  pinned_by  UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  pinned_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (chat_id, message_id)
);

CREATE INDEX chat_pins_recent_idx ON public.chat_pins(chat_id, pinned_at DESC);

-- ---------------------------------------------------------------------------
-- User chat folders
-- ---------------------------------------------------------------------------

CREATE TABLE public.chat_folders (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  name       VARCHAR(48) NOT NULL,
  position   INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (length(trim(name)) > 0),
  UNIQUE (user_id, name)
);

CREATE TABLE public.chat_folder_chats (
  folder_id UUID NOT NULL REFERENCES public.chat_folders(id) ON DELETE CASCADE,
  chat_id   UUID NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  position  INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (folder_id, chat_id)
);

-- ---------------------------------------------------------------------------
-- LUNARA: wallets and append-only double-entry ledger
-- ---------------------------------------------------------------------------

CREATE TABLE public.wallets (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  account_type   TEXT NOT NULL CHECK (account_type IN ('user', 'platform')),
  owner_user_id  UUID REFERENCES public.profiles(id) ON DELETE RESTRICT,
  account_key    TEXT,
  currency_code  TEXT NOT NULL DEFAULT 'LUNARA' CHECK (currency_code = 'LUNARA'),
  balance_units  BIGINT NOT NULL DEFAULT 0 CHECK (balance_units >= 0),
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (
    (account_type = 'user' AND owner_user_id IS NOT NULL AND account_key IS NULL)
    OR
    (account_type = 'platform' AND owner_user_id IS NULL AND account_key IS NOT NULL)
  )
);

CREATE OR REPLACE FUNCTION public.create_wallet_for_new_profile()
RETURNS trigger
LANGUAGE plpgsql
AS $
BEGIN
  INSERT INTO public.wallets(account_type, owner_user_id, currency_code, balance_units)
  VALUES ('user', NEW.id, 'LUNARA', 0)
  ON CONFLICT (owner_user_id, currency_code) WHERE owner_user_id IS NOT NULL
  DO NOTHING;
  RETURN NEW;
END;
$;

CREATE TRIGGER profiles_create_lunara_wallet
AFTER INSERT ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.create_wallet_for_new_profile();

CREATE UNIQUE INDEX wallets_user_currency_uq
  ON public.wallets(owner_user_id, currency_code)
  WHERE owner_user_id IS NOT NULL;

CREATE UNIQUE INDEX wallets_platform_key_currency_uq
  ON public.wallets(account_key, currency_code)
  WHERE account_type = 'platform';

CREATE TABLE public.wallet_transactions (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  idempotency_key VARCHAR(128) NOT NULL UNIQUE,
  transaction_type TEXT NOT NULL
                   CHECK (transaction_type IN (
                     'gift_purchase', 'gift_refund', 'transfer',
                     'top_up', 'withdrawal', 'admin_adjustment'
                   )),
  created_by      UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  reference_type  TEXT,
  reference_id    UUID,
  description     VARCHAR(255),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.wallet_entries (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  transaction_id  UUID NOT NULL REFERENCES public.wallet_transactions(id) ON DELETE RESTRICT,
  wallet_id       UUID NOT NULL REFERENCES public.wallets(id) ON DELETE RESTRICT,
  amount_units    BIGINT NOT NULL CHECK (amount_units <> 0),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (transaction_id, wallet_id)
);

CREATE OR REPLACE FUNCTION public.apply_wallet_entry_to_balance()
RETURNS trigger
LANGUAGE plpgsql
AS $
BEGIN
  UPDATE public.wallets
     SET balance_units = balance_units + NEW.amount_units
   WHERE id = NEW.wallet_id
     AND balance_units + NEW.amount_units >= 0;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Insufficient LUNARA balance or wallet does not exist';
  END IF;

  RETURN NEW;
END;
$;

CREATE TRIGGER wallet_entries_apply_balance
BEFORE INSERT ON public.wallet_entries
FOR EACH ROW EXECUTE FUNCTION public.apply_wallet_entry_to_balance();

CREATE INDEX wallet_entries_wallet_time_idx
  ON public.wallet_entries(wallet_id, created_at DESC);

-- Deferred validation means both sides can be inserted in one DB transaction,
-- then the complete ledger transaction is checked exactly once at COMMIT.
CREATE OR REPLACE FUNCTION public.assert_wallet_transaction_balanced()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  target_transaction_id UUID;
  entry_count INTEGER;
  amount_total NUMERIC;
BEGIN
  IF TG_TABLE_NAME = 'wallet_transactions' THEN
    target_transaction_id := NEW.id;
  ELSE
    IF TG_OP = 'DELETE' THEN
      target_transaction_id := OLD.transaction_id;
    ELSE
      target_transaction_id := NEW.transaction_id;
    END IF;
  END IF;

  SELECT count(*), COALESCE(sum(amount_units), 0)
    INTO entry_count, amount_total
    FROM public.wallet_entries
   WHERE transaction_id = target_transaction_id;

  IF entry_count <> 2 OR amount_total <> 0 THEN
    RAISE EXCEPTION
      'LUNARA ledger transaction % must have exactly two entries whose sum is zero (entries %, sum %)',
      target_transaction_id, entry_count, amount_total;
  END IF;

  RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER wallet_transaction_balanced_after_header
AFTER INSERT ON public.wallet_transactions
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION public.assert_wallet_transaction_balanced();

CREATE CONSTRAINT TRIGGER wallet_transaction_balanced_after_entries
AFTER INSERT ON public.wallet_entries
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION public.assert_wallet_transaction_balanced();

-- Ledger history cannot be rewritten or erased. Use compensating entries.
CREATE OR REPLACE FUNCTION public.prevent_ledger_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'LUNARA ledger records are append-only; create a compensating transaction';
END;
$$;

CREATE TRIGGER wallet_transactions_append_only
BEFORE UPDATE OR DELETE ON public.wallet_transactions
FOR EACH ROW EXECUTE FUNCTION public.prevent_ledger_mutation();

CREATE TRIGGER wallet_entries_append_only
BEFORE UPDATE OR DELETE ON public.wallet_entries
FOR EACH ROW EXECUTE FUNCTION public.prevent_ledger_mutation();

-- Platform treasury account receives the counter-entry for gift sales and
-- other platform-side movements. User wallets are created by trusted server code.
INSERT INTO public.wallets(account_type, account_key, currency_code, balance_units)
VALUES ('platform', 'platform_treasury', 'LUNARA', 0)
ON CONFLICT (account_key, currency_code) WHERE account_type = 'platform'
DO NOTHING;

-- ---------------------------------------------------------------------------
-- Gifts: catalogue and gift records
-- ---------------------------------------------------------------------------

CREATE TABLE public.gift_catalog (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code               VARCHAR(48) NOT NULL UNIQUE,
  name               VARCHAR(80) NOT NULL,
  description        VARCHAR(255),
  asset_storage_key  TEXT NOT NULL,
  rarity             TEXT NOT NULL DEFAULT 'common'
                     CHECK (rarity IN ('common', 'rare', 'epic', 'legendary', 'seasonal')),
  price_units        BIGINT NOT NULL CHECK (price_units >= 0),
  is_active          BOOLEAN NOT NULL DEFAULT true,
  display_order      INTEGER NOT NULL DEFAULT 0,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TRIGGER gift_catalog_set_updated_at
BEFORE UPDATE ON public.gift_catalog
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.user_gifts (
  id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sender_user_id        UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  recipient_user_id     UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  gift_catalog_id       UUID NOT NULL REFERENCES public.gift_catalog(id) ON DELETE RESTRICT,
  wallet_transaction_id UUID NOT NULL UNIQUE
                        REFERENCES public.wallet_transactions(id) ON DELETE RESTRICT,
  message               VARCHAR(300),
  is_visible_on_profile BOOLEAN NOT NULL DEFAULT true,
  created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (sender_user_id <> recipient_user_id)
);

CREATE INDEX user_gifts_recipient_time_idx
  ON public.user_gifts(recipient_user_id, created_at DESC);

CREATE INDEX user_gifts_sender_time_idx
  ON public.user_gifts(sender_user_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- Moderation intake
-- ---------------------------------------------------------------------------

CREATE TABLE public.user_reports (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_user_id  UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  target_user_id    UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  target_chat_id    UUID REFERENCES public.chats(id) ON DELETE SET NULL,
  target_message_id UUID REFERENCES public.messages(id) ON DELETE SET NULL,
  reason            TEXT NOT NULL
                    CHECK (reason IN ('spam', 'harassment', 'violence', 'fraud', 'illegal_content', 'other')),
  details           VARCHAR(2000),
  status            TEXT NOT NULL DEFAULT 'open'
                    CHECK (status IN ('open', 'reviewing', 'resolved', 'dismissed')),
  reviewed_by       UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  reviewed_at       TIMESTAMPTZ,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (target_user_id IS NOT NULL OR target_chat_id IS NOT NULL OR target_message_id IS NOT NULL)
);

CREATE INDEX user_reports_status_time_idx
  ON public.user_reports(status, created_at DESC);

COMMIT;
)
);

CREATE UNIQUE INDEX chats_username_lower_uq
  ON public.chats(lower(username))
  WHERE username IS NOT NULL;

CREATE INDEX chats_kind_created_at_idx ON public.chats(kind, created_at DESC);

CREATE TRIGGER chats_set_updated_at
BEFORE UPDATE ON public.chats
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.chat_members (
  chat_id          UUID NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  user_id          UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  role             TEXT NOT NULL DEFAULT 'member'
                   CHECK (role IN ('owner', 'admin', 'moderator', 'member')),
  membership_state TEXT NOT NULL DEFAULT 'active'
                   CHECK (membership_state IN ('active', 'left', 'banned', 'invited')),
  can_read_history BOOLEAN NOT NULL DEFAULT true,
  joined_at        TIMESTAMPTZ,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (chat_id, user_id)
);

CREATE INDEX chat_members_user_state_idx
  ON public.chat_members(user_id, membership_state, created_at DESC);

CREATE INDEX chat_members_chat_role_idx
  ON public.chat_members(chat_id, role);

-- ---------------------------------------------------------------------------
-- Messages, media metadata, delivery/read state, reactions, and pins
-- ---------------------------------------------------------------------------

CREATE TABLE public.messages (
  id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  chat_id               UUID NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  sender_id             UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  reply_to_message_id   UUID REFERENCES public.messages(id) ON DELETE SET NULL,
  message_type          TEXT NOT NULL DEFAULT 'text'
                        CHECK (message_type IN ('text', 'media', 'voice', 'video_note', 'file', 'system')),
  body                  TEXT,
  forwarded_from_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  forwarded_from_chat_id UUID REFERENCES public.chats(id) ON DELETE SET NULL,
  edited_at             TIMESTAMPTZ,
  deleted_at            TIMESTAMPTZ,
  created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (
    (message_type = 'system' AND sender_id IS NULL)
    OR
    (message_type <> 'system' AND sender_id IS NOT NULL)
  ),
  CHECK (body IS NULL OR length(body) <= 50000)
);

CREATE INDEX messages_chat_timeline_idx
  ON public.messages(chat_id, created_at DESC, id DESC);

CREATE INDEX messages_sender_timeline_idx
  ON public.messages(sender_id, created_at DESC);

CREATE INDEX messages_reply_idx
  ON public.messages(reply_to_message_id)
  WHERE reply_to_message_id IS NOT NULL;

CREATE TRIGGER messages_set_updated_at
BEFORE UPDATE ON public.messages
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.message_attachments (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  message_id         UUID NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  storage_key        TEXT NOT NULL UNIQUE,
  original_file_name VARCHAR(255),
  mime_type          VARCHAR(127) NOT NULL,
  byte_size          BIGINT NOT NULL CHECK (byte_size >= 0),
  width              INTEGER CHECK (width IS NULL OR width > 0),
  height             INTEGER CHECK (height IS NULL OR height > 0),
  duration_ms        INTEGER CHECK (duration_ms IS NULL OR duration_ms >= 0),
  created_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX message_attachments_message_idx
  ON public.message_attachments(message_id);

CREATE TABLE public.message_receipts (
  message_id   UUID NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  user_id      UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  delivered_at TIMESTAMPTZ,
  read_at      TIMESTAMPTZ,
  PRIMARY KEY (message_id, user_id),
  CHECK (read_at IS NULL OR delivered_at IS NOT NULL)
);

CREATE INDEX message_receipts_user_unread_idx
  ON public.message_receipts(user_id, read_at)
  WHERE read_at IS NULL;

CREATE TABLE public.message_reactions (
  message_id UUID NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  reaction   VARCHAR(16) NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (message_id, user_id, reaction)
);

CREATE INDEX message_reactions_message_idx
  ON public.message_reactions(message_id);

CREATE TABLE public.chat_pins (
  chat_id    UUID NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  message_id UUID NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  pinned_by  UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  pinned_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (chat_id, message_id)
);

CREATE INDEX chat_pins_recent_idx ON public.chat_pins(chat_id, pinned_at DESC);

-- ---------------------------------------------------------------------------
-- User chat folders
-- ---------------------------------------------------------------------------

CREATE TABLE public.chat_folders (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  name       VARCHAR(48) NOT NULL,
  position   INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (length(trim(name)) > 0),
  UNIQUE (user_id, name)
);

CREATE TABLE public.chat_folder_chats (
  folder_id UUID NOT NULL REFERENCES public.chat_folders(id) ON DELETE CASCADE,
  chat_id   UUID NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  position  INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (folder_id, chat_id)
);

-- ---------------------------------------------------------------------------
-- LUNARA: wallets and append-only double-entry ledger
-- ---------------------------------------------------------------------------

CREATE TABLE public.wallets (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  account_type   TEXT NOT NULL CHECK (account_type IN ('user', 'platform')),
  owner_user_id  UUID REFERENCES public.profiles(id) ON DELETE RESTRICT,
  account_key    TEXT,
  currency_code  TEXT NOT NULL DEFAULT 'LUNARA' CHECK (currency_code = 'LUNARA'),
  balance_units  BIGINT NOT NULL DEFAULT 0 CHECK (balance_units >= 0),
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (
    (account_type = 'user' AND owner_user_id IS NOT NULL AND account_key IS NULL)
    OR
    (account_type = 'platform' AND owner_user_id IS NULL AND account_key IS NOT NULL)
  )
);

CREATE OR REPLACE FUNCTION public.create_wallet_for_new_profile()
RETURNS trigger
LANGUAGE plpgsql
AS $
BEGIN
  INSERT INTO public.wallets(account_type, owner_user_id, currency_code, balance_units)
  VALUES ('user', NEW.id, 'LUNARA', 0)
  ON CONFLICT (owner_user_id, currency_code) WHERE owner_user_id IS NOT NULL
  DO NOTHING;
  RETURN NEW;
END;
$;

CREATE TRIGGER profiles_create_lunara_wallet
AFTER INSERT ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.create_wallet_for_new_profile();

CREATE UNIQUE INDEX wallets_user_currency_uq
  ON public.wallets(owner_user_id, currency_code)
  WHERE owner_user_id IS NOT NULL;

CREATE UNIQUE INDEX wallets_platform_key_currency_uq
  ON public.wallets(account_key, currency_code)
  WHERE account_type = 'platform';

CREATE TABLE public.wallet_transactions (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  idempotency_key VARCHAR(128) NOT NULL UNIQUE,
  transaction_type TEXT NOT NULL
                   CHECK (transaction_type IN (
                     'gift_purchase', 'gift_refund', 'transfer',
                     'top_up', 'withdrawal', 'admin_adjustment'
                   )),
  created_by      UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  reference_type  TEXT,
  reference_id    UUID,
  description     VARCHAR(255),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.wallet_entries (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  transaction_id  UUID NOT NULL REFERENCES public.wallet_transactions(id) ON DELETE RESTRICT,
  wallet_id       UUID NOT NULL REFERENCES public.wallets(id) ON DELETE RESTRICT,
  amount_units    BIGINT NOT NULL CHECK (amount_units <> 0),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (transaction_id, wallet_id)
);

CREATE OR REPLACE FUNCTION public.apply_wallet_entry_to_balance()
RETURNS trigger
LANGUAGE plpgsql
AS $
BEGIN
  UPDATE public.wallets
     SET balance_units = balance_units + NEW.amount_units
   WHERE id = NEW.wallet_id
     AND balance_units + NEW.amount_units >= 0;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Insufficient LUNARA balance or wallet does not exist';
  END IF;

  RETURN NEW;
END;
$;

CREATE TRIGGER wallet_entries_apply_balance
BEFORE INSERT ON public.wallet_entries
FOR EACH ROW EXECUTE FUNCTION public.apply_wallet_entry_to_balance();

CREATE INDEX wallet_entries_wallet_time_idx
  ON public.wallet_entries(wallet_id, created_at DESC);

-- Deferred validation means both sides can be inserted in one DB transaction,
-- then the complete ledger transaction is checked exactly once at COMMIT.
CREATE OR REPLACE FUNCTION public.assert_wallet_transaction_balanced()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  target_transaction_id UUID;
  entry_count INTEGER;
  amount_total NUMERIC;
BEGIN
  IF TG_TABLE_NAME = 'wallet_transactions' THEN
    target_transaction_id := NEW.id;
  ELSE
    IF TG_OP = 'DELETE' THEN
      target_transaction_id := OLD.transaction_id;
    ELSE
      target_transaction_id := NEW.transaction_id;
    END IF;
  END IF;

  SELECT count(*), COALESCE(sum(amount_units), 0)
    INTO entry_count, amount_total
    FROM public.wallet_entries
   WHERE transaction_id = target_transaction_id;

  IF entry_count <> 2 OR amount_total <> 0 THEN
    RAISE EXCEPTION
      'LUNARA ledger transaction % must have exactly two entries whose sum is zero (entries %, sum %)',
      target_transaction_id, entry_count, amount_total;
  END IF;

  RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER wallet_transaction_balanced_after_header
AFTER INSERT ON public.wallet_transactions
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION public.assert_wallet_transaction_balanced();

CREATE CONSTRAINT TRIGGER wallet_transaction_balanced_after_entries
AFTER INSERT ON public.wallet_entries
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION public.assert_wallet_transaction_balanced();

-- Ledger history cannot be rewritten or erased. Use compensating entries.
CREATE OR REPLACE FUNCTION public.prevent_ledger_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'LUNARA ledger records are append-only; create a compensating transaction';
END;
$$;

CREATE TRIGGER wallet_transactions_append_only
BEFORE UPDATE OR DELETE ON public.wallet_transactions
FOR EACH ROW EXECUTE FUNCTION public.prevent_ledger_mutation();

CREATE TRIGGER wallet_entries_append_only
BEFORE UPDATE OR DELETE ON public.wallet_entries
FOR EACH ROW EXECUTE FUNCTION public.prevent_ledger_mutation();

-- Platform treasury account receives the counter-entry for gift sales and
-- other platform-side movements. User wallets are created by trusted server code.
INSERT INTO public.wallets(account_type, account_key, currency_code, balance_units)
VALUES ('platform', 'platform_treasury', 'LUNARA', 0)
ON CONFLICT (account_key, currency_code) WHERE account_type = 'platform'
DO NOTHING;

-- ---------------------------------------------------------------------------
-- Gifts: catalogue and gift records
-- ---------------------------------------------------------------------------

CREATE TABLE public.gift_catalog (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code               VARCHAR(48) NOT NULL UNIQUE,
  name               VARCHAR(80) NOT NULL,
  description        VARCHAR(255),
  asset_storage_key  TEXT NOT NULL,
  rarity             TEXT NOT NULL DEFAULT 'common'
                     CHECK (rarity IN ('common', 'rare', 'epic', 'legendary', 'seasonal')),
  price_units        BIGINT NOT NULL CHECK (price_units >= 0),
  is_active          BOOLEAN NOT NULL DEFAULT true,
  display_order      INTEGER NOT NULL DEFAULT 0,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TRIGGER gift_catalog_set_updated_at
BEFORE UPDATE ON public.gift_catalog
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.user_gifts (
  id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sender_user_id        UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  recipient_user_id     UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  gift_catalog_id       UUID NOT NULL REFERENCES public.gift_catalog(id) ON DELETE RESTRICT,
  wallet_transaction_id UUID NOT NULL UNIQUE
                        REFERENCES public.wallet_transactions(id) ON DELETE RESTRICT,
  message               VARCHAR(300),
  is_visible_on_profile BOOLEAN NOT NULL DEFAULT true,
  created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (sender_user_id <> recipient_user_id)
);

CREATE INDEX user_gifts_recipient_time_idx
  ON public.user_gifts(recipient_user_id, created_at DESC);

CREATE INDEX user_gifts_sender_time_idx
  ON public.user_gifts(sender_user_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- Moderation intake
-- ---------------------------------------------------------------------------

CREATE TABLE public.user_reports (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_user_id  UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  target_user_id    UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  target_chat_id    UUID REFERENCES public.chats(id) ON DELETE SET NULL,
  target_message_id UUID REFERENCES public.messages(id) ON DELETE SET NULL,
  reason            TEXT NOT NULL
                    CHECK (reason IN ('spam', 'harassment', 'violence', 'fraud', 'illegal_content', 'other')),
  details           VARCHAR(2000),
  status            TEXT NOT NULL DEFAULT 'open'
                    CHECK (status IN ('open', 'reviewing', 'resolved', 'dismissed')),
  reviewed_by       UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  reviewed_at       TIMESTAMPTZ,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (target_user_id IS NOT NULL OR target_chat_id IS NOT NULL OR target_message_id IS NOT NULL)
);

CREATE INDEX user_reports_status_time_idx
  ON public.user_reports(status, created_at DESC);

COMMIT;
