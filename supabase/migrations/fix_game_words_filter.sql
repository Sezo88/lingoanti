-- ============================================
-- FIX: Tüm kelime seçim fonksiyonlarını düzelt:
-- 1) game_words tablosunu kullan (words DEĞİL)
-- 2) filter_status = 'approved' filtresi ekle
-- 3) Mixed mode (word_length=0) desteği ekle
-- ============================================

-- 1. start_room_game - TURNUVA DAHİL TÜM MODLAR BUNU ÇAĞIRIYOR
CREATE OR REPLACE FUNCTION start_room_game(
  p_room_id UUID,
  p_word_count INT DEFAULT 5,
  p_word_length INT DEFAULT 5
)
RETURNS VOID AS $$
DECLARE
  v_words TEXT[];
  v_game_mode TEXT;
  v_participant_ids UUID[];
  v_rounds_total INT;
BEGIN
  SELECT game_mode INTO v_game_mode FROM rooms WHERE id = p_room_id;

  -- Rastgele kelimeler seç (SADECE onaylanmış game_words tablosundan)
  -- Mixed mode: p_word_length = 0 ise 4-7 arası karışık uzunluk
  SELECT ARRAY(
    SELECT word FROM game_words 
    WHERE (
        (p_word_length = 0 AND length BETWEEN 4 AND 7) 
        OR 
        (p_word_length > 0 AND length = p_word_length)
    )
    AND filter_status = 'approved'
    ORDER BY RANDOM() 
    LIMIT p_word_count
  ) INTO v_words;

  -- Oyunu başlat
  UPDATE rooms 
  SET status = 'playing', 
      game_words = v_words,
      game_state = '{
        "guesses": [],
        "results": [],
        "currentWordIndex": 0
      }'::jsonb
  WHERE id = p_room_id;

  -- Turn-based mode için ek ayarlar
  IF v_game_mode = 'turn_based' THEN
    SELECT ARRAY_AGG(user_id ORDER BY RANDOM()) INTO v_participant_ids
    FROM room_participants
    WHERE room_id = p_room_id;

    v_rounds_total := p_word_count;

    UPDATE rooms
    SET config = jsonb_set(
      jsonb_set(
        jsonb_set(
          jsonb_set(
            COALESCE(config, '{}'::jsonb),
            '{turnOrder}', 
            to_jsonb(v_participant_ids), 
            true
          ),
          '{currentTurn}', '0'::jsonb, true
        ),
        '{roundsTotal}', to_jsonb(v_rounds_total), true
      ),
      '{turnStartTime}', to_jsonb((EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT), true
    )
    WHERE id = p_room_id;
  END IF;

  -- Katılımcıları 'playing' yap
  UPDATE room_participants 
  SET status = 'playing' 
  WHERE room_id = p_room_id;
END;
$$ LANGUAGE plpgsql;


-- 2. find_match (1v1 eşleşme)
CREATE OR REPLACE FUNCTION find_match(p_user_id UUID)
RETURNS UUID AS $$
DECLARE
  v_opponent_id UUID;
  v_game_id UUID;
  v_word TEXT;
  v_word_length INT;
BEGIN
  SELECT user_id INTO v_opponent_id
  FROM matchmaking_queue
  WHERE user_id != p_user_id
  ORDER BY created_at ASC
  LIMIT 1
  FOR UPDATE SKIP LOCKED;

  IF v_opponent_id IS NOT NULL THEN
    v_word_length := 5; 
    -- SADECE onaylanmış game_words tablosundan seç
    SELECT word INTO v_word FROM game_words 
    WHERE length = v_word_length 
    AND filter_status = 'approved'
    ORDER BY RANDOM() LIMIT 1;
    
    IF v_word IS NULL THEN
        v_word := 'KALEM';
    END IF;

    INSERT INTO games (player1_id, player2_id, current_turn, status, word_length, target_word)
    VALUES (v_opponent_id, p_user_id, v_opponent_id, 'active', v_word_length, v_word)
    RETURNING id INTO v_game_id;

    DELETE FROM matchmaking_queue WHERE user_id IN (p_user_id, v_opponent_id);

    RETURN v_game_id;
  
  ELSE
    INSERT INTO matchmaking_queue (user_id)
    VALUES (p_user_id)
    ON CONFLICT (user_id) DO NOTHING;
    
    RETURN NULL;
  END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;


-- 3. advance_game_round (el ilerleme)
CREATE OR REPLACE FUNCTION advance_game_round(p_game_id UUID, p_expected_round INTEGER)
RETURNS JSON AS $$
DECLARE
    v_game games%ROWTYPE;
    v_new_length INTEGER;
    v_new_word TEXT;
    v_next_starter UUID;
BEGIN
    SELECT * INTO v_game FROM games WHERE id = p_game_id FOR UPDATE;

    IF NOT FOUND THEN
        RETURN json_build_object('success', false, 'error', 'Game not found');
    END IF;

    IF v_game.status = 'finished' THEN
        RETURN json_build_object('success', false, 'error', 'Game is finished');
    END IF;

    IF v_game.current_round != p_expected_round THEN
         RETURN json_build_object(
            'success', true, 
            'new_round', v_game.current_round, 
            'message', 'Round already advanced'
         );
    END IF;

    IF v_game.mixed_mode THEN
        v_new_length := FLOOR(RANDOM() * 4) + 4;
    ELSE
        v_new_length := v_game.word_length;
    END IF;

    -- SADECE onaylanmış game_words tablosundan seç
    SELECT word INTO v_new_word 
    FROM game_words 
    WHERE length = v_new_length 
    AND filter_status = 'approved'
    ORDER BY RANDOM() 
    LIMIT 1;

    IF v_new_word IS NULL THEN
         RETURN json_build_object('success', false, 'error', 'No word found for length ' || v_new_length);
    END IF;

    IF (v_game.current_round + 1) % 2 = 1 THEN
        v_next_starter := v_game.player1_id;
    ELSE
        v_next_starter := v_game.player2_id;
    END IF;

    UPDATE games 
    SET 
        current_round = current_round + 1,
        target_word = v_new_word,
        word_length = v_new_length,
        current_turn = v_next_starter,
        round_message = NULL,
        turn_started_at = NULL,
        updated_at = NOW()
    WHERE id = p_game_id;

    RETURN json_build_object(
        'success', true,
        'new_round', v_game.current_round + 1,
        'new_word', v_new_word,
        'starter', v_next_starter
    );

EXCEPTION WHEN others THEN
    RETURN json_build_object('success', false, 'error', SQLERRM);
END;
$$ LANGUAGE plpgsql;


-- 4. Kontrol: Onaylanmış kelime sayısını görmek için
-- SELECT filter_status, COUNT(*) FROM game_words GROUP BY filter_status;
