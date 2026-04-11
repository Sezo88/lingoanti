-- ==========================================
-- MANUAL FIX SCRIPT (CONSOLIDATED)
-- Add missing 'used_at' column to joker_usage 
-- ==========================================

-- 1. Add used_at column to joker_usage
ALTER TABLE joker_usage ADD COLUMN IF NOT EXISTS used_at TIMESTAMPTZ DEFAULT NOW();

-- 2. Migrate existing created_at data to used_at for backwards compatibility
UPDATE joker_usage SET used_at = created_at WHERE used_at IS NULL;

-- 3. Update the spend_tickets RPC function if it explicitly defines columns
CREATE OR REPLACE FUNCTION spend_tickets(
  p_user_id UUID,
  p_amount INT,
  p_joker_type TEXT,
  p_game_id UUID DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_current_tickets INT;
BEGIN
  -- Mevcut bilet sayısını al
  SELECT tickets INTO v_current_tickets
  FROM user_currency
  WHERE user_id = p_user_id;

  -- Yeterli bilet var mı?
  IF v_current_tickets IS NULL OR v_current_tickets < p_amount THEN
    RETURN FALSE;
  END IF;

  -- Bilet harca
  UPDATE user_currency
  SET tickets = tickets - p_amount,
      updated_at = NOW()
  WHERE user_id = p_user_id;

  -- Kullanım kaydı oluştur (Hem created_at hem used_at dolar)
  INSERT INTO joker_usage (user_id, game_id, joker_type, cost, used_at)
  VALUES (p_user_id, p_game_id, p_joker_type, p_amount, NOW());

  RETURN TRUE;
END;
$$;

GRANT EXECUTE ON FUNCTION spend_tickets(UUID, INT, TEXT, UUID) TO postgres, anon, authenticated, service_role;
