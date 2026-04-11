-- ==========================================
-- MANUAL FIX SCRIPT (CONSOLIDATED)
-- Add timeout enforcement and kick inactive players
-- ==========================================

-- 1. Add missed turn counters
ALTER TABLE games ADD COLUMN IF NOT EXISTS player1_missed_turns INT DEFAULT 0;
ALTER TABLE games ADD COLUMN IF NOT EXISTS player2_missed_turns INT DEFAULT 0;

-- 2. Create force_timeout function
CREATE OR REPLACE FUNCTION force_timeout(p_game_id UUID)
RETURNS JSONB AS $$
DECLARE
    v_game RECORD;
    v_opponent_id UUID;
    v_missed_turns INT;
BEGIN
    -- Get game details
    SELECT * INTO v_game 
    FROM games 
    WHERE id = p_game_id AND status = 'active';

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'message', 'Game not active or not found');
    END IF;

    -- Check if time is actually up (with 1-2 second buffer for lag)
    IF v_game.duration > 0 AND EXTRACT(EPOCH FROM (NOW() - v_game.turn_started_at)) >= (v_game.duration - 1) THEN
        
        -- Determine opponent and increment missed turns for the CURRENT player
        IF v_game.current_turn = v_game.player1_id THEN
            v_opponent_id := v_game.player2_id;
            
            UPDATE games 
            SET player1_missed_turns = player1_missed_turns + 1
            WHERE id = p_game_id
            RETURNING player1_missed_turns INTO v_missed_turns;
        ELSE
            v_opponent_id := v_game.player1_id;
            
            UPDATE games 
            SET player2_missed_turns = player2_missed_turns + 1
            WHERE id = p_game_id
            RETURNING player2_missed_turns INTO v_missed_turns;
        END IF;

        -- Check if player should be kicked (missed 2 turns in a row)
        IF v_missed_turns >= 2 THEN
            -- Inactive player forfeits
            PERFORM forfeit_game_v2(p_game_id, v_game.current_turn);
            RETURN jsonb_build_object('success', true, 'action', 'forfeit', 'message', 'Player kicked for inactivity');
        END IF;

        -- Otherwise, just switch turn
        UPDATE games
        SET current_turn = v_opponent_id,
            turn_started_at = NOW()
        WHERE id = p_game_id;

        RETURN jsonb_build_object('success', true, 'action', 'switch_turn', 'message', 'Turn switched due to timeout');
    END IF;

    RETURN jsonb_build_object('success', false, 'message', 'Time is not up yet');
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

GRANT EXECUTE ON FUNCTION force_timeout(UUID) TO postgres, anon, authenticated, service_role;

-- 3. Reset missed turns on valid move (trigger or function modification)
-- We will just do this via a trigger on game_moves table
CREATE OR REPLACE FUNCTION reset_missed_turns_on_move()
RETURNS TRIGGER AS $$
DECLARE
    v_game RECORD;
BEGIN
    SELECT * INTO v_game FROM games WHERE id = NEW.game_id;
    
    IF v_game.player1_id = NEW.player_id THEN
        UPDATE games SET player1_missed_turns = 0 WHERE id = NEW.game_id;
    ELSIF v_game.player2_id = NEW.player_id THEN
        UPDATE games SET player2_missed_turns = 0 WHERE id = NEW.game_id;
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS reset_missed_turns_trigger ON game_moves;
CREATE TRIGGER reset_missed_turns_trigger
AFTER INSERT ON game_moves
FOR EACH ROW
EXECUTE FUNCTION reset_missed_turns_on_move();
