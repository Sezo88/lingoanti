-- Migration: Pratik Modu En Yüksek Skorlar (Users Tablosunda)
-- practice_scores tablosu yerine users tablosunda best score alanları tutuyoruz

-- =============================================
-- 1. Users tablosuna pratik best score alanları ekle
-- =============================================
ALTER TABLE users ADD COLUMN IF NOT EXISTS practice_best_4 INTEGER DEFAULT 0;
ALTER TABLE users ADD COLUMN IF NOT EXISTS practice_best_5 INTEGER DEFAULT 0;
ALTER TABLE users ADD COLUMN IF NOT EXISTS practice_best_6 INTEGER DEFAULT 0;
ALTER TABLE users ADD COLUMN IF NOT EXISTS practice_best_7 INTEGER DEFAULT 0;
ALTER TABLE users ADD COLUMN IF NOT EXISTS practice_best_mixed INTEGER DEFAULT 0;

-- =============================================
-- 2. Pratik modu leaderboard RPC fonksiyonu
-- Users tablosundan en yüksek skorları çeker
-- =============================================
CREATE OR REPLACE FUNCTION get_practice_leaderboard(
  p_word_length INT,
  p_limit INT DEFAULT 10
)
RETURNS TABLE (
  rank BIGINT,
  user_id UUID,
  username TEXT,
  display_name TEXT,
  avatar_url TEXT,
  avatar_id INT,
  best_score INT
) AS $$
DECLARE
  score_column TEXT;
BEGIN
  -- Harf sayısına göre kolon belirle
  CASE p_word_length
    WHEN 4 THEN score_column := 'practice_best_4';
    WHEN 5 THEN score_column := 'practice_best_5';
    WHEN 6 THEN score_column := 'practice_best_6';
    WHEN 7 THEN score_column := 'practice_best_7';
    ELSE score_column := 'practice_best_mixed';
  END CASE;

  RETURN QUERY EXECUTE format(
    'SELECT
      ROW_NUMBER() OVER (ORDER BY u.%I DESC) as rank,
      u.id as user_id,
      u.username,
      u.display_name,
      u.avatar_url,
      u.avatar_id,
      u.%I as best_score
    FROM users u
    WHERE u.%I > 0
    ORDER BY u.%I DESC
    LIMIT $1',
    score_column, score_column, score_column, score_column
  ) USING p_limit;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- =============================================
-- 3. Kişisel en iyi skoru getiren RPC (güncellendi)
-- =============================================
CREATE OR REPLACE FUNCTION get_practice_best(
  p_user_id UUID,
  p_word_length INT
)
RETURNS INT AS $$
DECLARE
  v_score INT;
BEGIN
  CASE p_word_length
    WHEN 4 THEN SELECT practice_best_4 INTO v_score FROM users WHERE id = p_user_id;
    WHEN 5 THEN SELECT practice_best_5 INTO v_score FROM users WHERE id = p_user_id;
    WHEN 6 THEN SELECT practice_best_6 INTO v_score FROM users WHERE id = p_user_id;
    WHEN 7 THEN SELECT practice_best_7 INTO v_score FROM users WHERE id = p_user_id;
    ELSE SELECT practice_best_mixed INTO v_score FROM users WHERE id = p_user_id;
  END CASE;

  RETURN COALESCE(v_score, 0);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- =============================================
-- 4. Skor güncelleme RPC (sadece daha yüksekse günceller)
-- =============================================
CREATE OR REPLACE FUNCTION update_practice_best(
  p_user_id UUID,
  p_word_length INT,
  p_score INT
)
RETURNS BOOLEAN AS $$
DECLARE
  v_current INT;
  v_updated BOOLEAN := FALSE;
BEGIN
  CASE p_word_length
    WHEN 4 THEN
      SELECT practice_best_4 INTO v_current FROM users WHERE id = p_user_id;
      IF p_score > COALESCE(v_current, 0) THEN
        UPDATE users SET practice_best_4 = p_score WHERE id = p_user_id;
        v_updated := TRUE;
      END IF;
    WHEN 5 THEN
      SELECT practice_best_5 INTO v_current FROM users WHERE id = p_user_id;
      IF p_score > COALESCE(v_current, 0) THEN
        UPDATE users SET practice_best_5 = p_score WHERE id = p_user_id;
        v_updated := TRUE;
      END IF;
    WHEN 6 THEN
      SELECT practice_best_6 INTO v_current FROM users WHERE id = p_user_id;
      IF p_score > COALESCE(v_current, 0) THEN
        UPDATE users SET practice_best_6 = p_score WHERE id = p_user_id;
        v_updated := TRUE;
      END IF;
    WHEN 7 THEN
      SELECT practice_best_7 INTO v_current FROM users WHERE id = p_user_id;
      IF p_score > COALESCE(v_current, 0) THEN
        UPDATE users SET practice_best_7 = p_score WHERE id = p_user_id;
        v_updated := TRUE;
      END IF;
    ELSE
      SELECT practice_best_mixed INTO v_current FROM users WHERE id = p_user_id;
      IF p_score > COALESCE(v_current, 0) THEN
        UPDATE users SET practice_best_mixed = p_score WHERE id = p_user_id;
        v_updated := TRUE;
      END IF;
  END CASE;

  RETURN v_updated;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
