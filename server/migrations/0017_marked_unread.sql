-- « Marquer comme non lu » (swipe on the conversation list, like WhatsApp): a mark of my own, beside
-- my read position, which it never moves (others still see what I have read). Cleared by any
-- PUT /conversations/{id}/read. Additive: a rolled-back binary ignores it and the mark disappears.
ALTER TABLE members ADD COLUMN marked_unread BOOLEAN NOT NULL DEFAULT false;
