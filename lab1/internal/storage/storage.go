// Package storage хранит соответствие короткого кода и исходной ссылки.
package storage

import (
	"errors"
	"sync"
)

// ErrCodeTaken возвращается, если код уже занят другой ссылкой.
var ErrCodeTaken = errors.New("code already taken")

// Storage — хранилище ссылок.
type Storage interface {
	// Save атомарно сохраняет ссылку под свободным кодом.
	Save(code, url string) error
	// Lookup возвращает ссылку по коду.
	Lookup(code string) (url string, ok bool)
}

type memoryStorage struct {
	mu    sync.RWMutex
	links map[string]string
}

// New создаёт потокобезопасное хранилище в памяти.
func New() Storage {
	return &memoryStorage{links: make(map[string]string)}
}

// Save проверяет и записывает под одной эксклюзивной блокировкой, поэтому две
// параллельные операции не могут успешно занять один и тот же код.
func (s *memoryStorage) Save(code, url string) error {
	s.mu.Lock()
	defer s.mu.Unlock()

	if _, exists := s.links[code]; exists {
		return ErrCodeTaken
	}
	s.links[code] = url
	return nil
}

// Lookup допускает одновременное чтение, но исключает чтение во время записи.
func (s *memoryStorage) Lookup(code string) (string, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()

	url, ok := s.links[code]
	return url, ok
}
