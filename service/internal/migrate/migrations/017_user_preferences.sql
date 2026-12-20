ALTER TABLE users ADD COLUMN preferred_currency TEXT;
ALTER TABLE users ADD COLUMN preferred_payment_method_id INTEGER REFERENCES payment_methods(id)
