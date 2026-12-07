-- Per-user message style (backlog batch 1). Additive: NULL = the default bubbles.
ALTER TABLE users ADD COLUMN bubble_color TEXT;   -- "#RRGGBB"
ALTER TABLE users ADD COLUMN text_color TEXT;     -- "#RRGGBB", contrast >= 4.5 with bubble_color
ALTER TABLE users ADD COLUMN font TEXT;           -- default | rounded | serif | monospaced
