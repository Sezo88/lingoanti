-- ==========================================
-- MANUAL FIX SCRIPT (CONSOLIDATED)
-- 1. Fix Tournament Countdown Stopping
-- 2. Fix Email showing as Username
-- ==========================================

-- 1. FIX COUNTDOWN STOPPING
CREATE OR REPLACE FUNCTION cancel_tournament_search(
  p_user_id UUID DEFAULT NULL,
  p_lobby_id UUID DEFAULT NULL
)
RETURNS VOID AS $$
DECLARE
  v_waiting_room_id UUID;
  v_room_id UUID;
  v_is_team BOOLEAN;
  v_count INTEGER;
BEGIN
  v_is_team := (p_lobby_id IS NOT NULL);

  -- 1. Remove from Queue
  IF v_is_team THEN
    DELETE FROM tournament_queue WHERE lobby_id = p_lobby_id;
  ELSE
    DELETE FROM tournament_queue WHERE user_id = p_user_id;
  END IF;

  -- 2. Find Waiting Room user is in (via room_participants)
  SELECT r.id, wr.id INTO v_room_id, v_waiting_room_id
  FROM rooms r
  JOIN tournament_waiting_rooms wr ON wr.room_id = r.id
  JOIN room_participants rp ON rp.room_id = r.id
  WHERE (rp.user_id = p_user_id OR (v_is_team AND rp.user_id IN (
      SELECT user_id FROM tournament_lobby_members WHERE lobby_id = p_lobby_id
  )))
  AND wr.status IN ('filling', 'countdown');

  IF v_room_id IS NOT NULL THEN
    -- Remove participant(s)
    IF v_is_team THEN
       DELETE FROM room_participants 
       WHERE room_id = v_room_id 
       AND user_id IN (SELECT user_id FROM tournament_lobby_members WHERE lobby_id = p_lobby_id);
       
       GET DIAGNOSTICS v_count = ROW_COUNT;
    ELSE
       DELETE FROM room_participants 
       WHERE room_id = v_room_id AND user_id = p_user_id;
       
       v_count := 1;
    END IF;

    -- CRITICAL FIX: Update count and conditionally stop countdown in ONE atomic query
    UPDATE tournament_waiting_rooms
    SET 
        current_players = GREATEST(0, current_players - v_count),
        status = CASE 
            WHEN (current_players - v_count) < min_players THEN 'filling'
            ELSE status
        END,
        countdown_started_at = CASE 
            WHEN (current_players - v_count) < min_players THEN NULL
            ELSE countdown_started_at
        END
    WHERE id = v_waiting_room_id;

  END IF;

END;
$$ LANGUAGE plpgsql SECURITY DEFINER;


-- 2. FIX USERNAME (Email @ split)
-- This function triggers automatically when a new user signs up in Supabase Auth
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER AS $$
DECLARE
  v_username TEXT;
BEGIN
  -- 1. Check if username is provided in raw_user_meta_data
  IF new.raw_user_meta_data->>'username' IS NOT NULL THEN
    v_username := new.raw_user_meta_data->>'username';
  ELSE
    -- 2. If not, use the part of email before '@' symbol
    v_username := split_part(new.email, '@', 1);
  END IF;

  -- 3. Insert into public.users table
  INSERT INTO public.users (id, username, avatar_url, updated_at)
  VALUES (
    new.id,
    v_username,
    COALESCE(new.raw_user_meta_data->>'avatar_url', ''),
    NOW()
  );

  RETURN new;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Update existing users whose username contains '@'
UPDATE public.users 
SET username = split_part(username, '@', 1) 
WHERE username LIKE '%@%';
