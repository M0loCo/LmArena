package storage

import (
	"errors"
	"sync"
)

var ErrCodeTaken = errors.New("code already taken")

type Storage interface {
	Save(code, url string) error
	Lookup(code string) (url string, ok bool)
}

type memoryStorage struct {
	mu    sync.RWMutex
	links map[string]string
}

func New() Storage {
	return &memoryStorage{links: make(map[string]string)}
}

func (s *memoryStorage) Save(code, url string) error {
	s.mu.Lock()
	defer s.mu.Unlock()

	if _, exists := s.links[code]; exists {
		return ErrCodeTaken
	}
	s.links[code] = url
	return nil
}

func (s *memoryStorage) Lookup(code string) (string, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()

	url, ok := s.links[code]
	return url, ok
}
