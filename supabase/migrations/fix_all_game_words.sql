-- ==========================================
-- MANUAL FIX SCRIPT (CONSOLIDATED)
-- Forces ALL game modes to ONLY use 'game_words' with filter_status = 'approved'
-- ==========================================

-- 1. Update Matchmaking Function (Quick Modes)
CREATE OR REPLACE FUNCTION find_match(p_user_id UUID)
RETURNS UUID AS $$
DECLARE
    v_match_id UUID;
    v_opponent_id UUID;
    v_game_id UUID;
    v_room_id UUID;
    v_queue_record RECORD;
    v_initial_word TEXT;
BEGIN
    ALTER TABLE games ADD COLUMN IF NOT EXISTS game_mode TEXT DEFAULT 'arena';

    DELETE FROM matchmaking_queue WHERE user_id = p_user_id;

    SELECT * INTO v_queue_record
    FROM matchmaking_queue
    WHERE user_id != p_user_id
    ORDER BY created_at ASC
    LIMIT 1
    FOR UPDATE SKIP LOCKED;

    IF v_queue_record.user_id IS NOT NULL THEN
        v_opponent_id := v_queue_record.user_id;
        DELETE FROM matchmaking_queue WHERE user_id = v_opponent_id;

        -- FIX: Use game_words and approved only
        SELECT word INTO v_initial_word FROM game_words WHERE filter_status = 'approved' AND length BETWEEN 4 AND 7 ORDER BY RANDOM() LIMIT 1;

        IF v_initial_word IS NULL THEN
            v_initial_word := 'START'; 
        END IF;

        INSERT INTO games (player1_id, player2_id, status, best_of, word_length, target_word, mixed_mode, current_turn, current_round, duration, game_mode)
        VALUES (v_opponent_id, p_user_id, 'active', 3, length(v_initial_word), v_initial_word, true, v_opponent_id, 1, 60, 'quick')
        RETURNING id INTO v_game_id;

        -- FIX: Use game_words and approved only for Room initialization
        INSERT INTO rooms (
            host_id, 
            status, 
            game_mode, 
            game_words, 
            config
        )
        VALUES (
            v_opponent_id, 
            'playing',
            'arena',
            (SELECT ARRAY(SELECT word FROM game_words WHERE filter_status = 'approved' AND length = 5 ORDER BY RANDOM() LIMIT 3)), 
            jsonb_build_object(
                'isPublic', false,
                'maxPlayers', 2,
                'wordCount', 3,
                'wordLength', 5,
                'duration', 90, 
                'gameMode', 'arena',
                'roundsTotal', 3
            )
        )
        RETURNING id INTO v_room_id;

        INSERT INTO room_participants (room_id, user_id, status)
        VALUES 
            (v_room_id, v_opponent_id, 'playing'),
            (v_room_id, p_user_id, 'playing');

        RETURN v_game_id;
    ELSE
        INSERT INTO matchmaking_queue (user_id) VALUES (p_user_id);
        RETURN NULL;
    END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;


-- 2. Update Room Initiation for Wordrace, Turnbase, Tournament and friends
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

  -- FIX: Use game_words table with approved filter across all rooms!
  SELECT ARRAY(
    SELECT word FROM game_words 
    WHERE filter_status = 'approved' AND (
        (p_word_length = 0 AND length BETWEEN 4 AND 7) 
        OR 
        (p_word_length > 0 AND length = p_word_length)
    )
    ORDER BY RANDOM() 
    LIMIT p_word_count
  ) INTO v_words;

  UPDATE rooms 
  SET status = 'playing', 
      game_words = v_words,
      game_state = '{
        "guesses": [],
        "results": [],
        "currentWordIndex": 0
      }'::jsonb
  WHERE id = p_room_id;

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

-- Grant Execute Permissions
GRANT EXECUTE ON FUNCTION find_match(UUID) TO postgres, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION start_room_game(UUID, INT, INT) TO postgres, anon, authenticated, service_role;
