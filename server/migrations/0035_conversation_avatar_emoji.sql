-- A group's picture can be an emoji instead of a photo (PATCH /conversations/{id} `avatar_emoji`). The server keeps
-- photo and emoji exclusive; no constraint enforces it so that a rolled-back binary can still set a photo on a group
-- that has an emoji (the apps draw the photo first). Additive: a rolled-back binary ignores the column.
ALTER TABLE conversations ADD COLUMN avatar_emoji TEXT;
