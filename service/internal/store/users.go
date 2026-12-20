package store

import (
	"context"
	"database/sql"

	"github.com/afahmip/meowth/internal/model"
)

type UserStore struct {
	db *sql.DB
}

func NewUserStore(db *sql.DB) *UserStore {
	return &UserStore{db: db}
}

const userColumns = `id, name, preferred_currency, preferred_payment_method_id, created_at`

func scanUser(row interface{ Scan(...any) error }, u *model.User) error {
	return row.Scan(&u.ID, &u.Name, &u.PreferredCurrency, &u.PreferredPaymentMethodID, &u.CreatedAt)
}

func (s *UserStore) List(ctx context.Context) ([]model.User, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT `+userColumns+` FROM users ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var users []model.User
	for rows.Next() {
		var u model.User
		if err := scanUser(rows, &u); err != nil {
			return nil, err
		}
		users = append(users, u)
	}
	if users == nil {
		users = []model.User{}
	}
	return users, nil
}

// Get returns nil when no such user exists.
func (s *UserStore) Get(ctx context.Context, id int64) (*model.User, error) {
	var u model.User
	err := scanUser(s.db.QueryRowContext(ctx, `SELECT `+userColumns+` FROM users WHERE id = ?`, id), &u)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &u, nil
}

func (s *UserStore) Exists(ctx context.Context, id int64) (bool, error) {
	var count int
	err := s.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM users WHERE id = ?`, id).Scan(&count)
	return count > 0, err
}

func (s *UserStore) SetPreferences(ctx context.Context, id int64, p model.UserPreferences) error {
	_, err := s.db.ExecContext(ctx, `
		UPDATE users SET preferred_currency = ?, preferred_payment_method_id = ?
		WHERE id = ?`,
		p.PreferredCurrency, p.PreferredPaymentMethodID, id,
	)
	return err
}
