package storage

import (
	"errors"
	"fmt"
	"sync"
	"testing"
)

func TestSaveAndLookup(t *testing.T) {
	s := New()

	if err := s.Save("abc", "https://example.com"); err != nil {
		t.Fatalf("Save: %v", err)
	}

	got, ok := s.Lookup("abc")
	if !ok {
		t.Fatal("Lookup: код не найден")
	}
	if got != "https://example.com" {
		t.Fatalf("Lookup = %q, ожидалось %q", got, "https://example.com")
	}
}

func TestSaveRejectsTakenCode(t *testing.T) {
	s := New()

	if err := s.Save("abc", "https://first.example"); err != nil {
		t.Fatalf("Save: %v", err)
	}

	if err := s.Save("abc", "https://second.example"); !errors.Is(err, ErrCodeTaken) {
		t.Fatalf("Save на занятый код вернул %v, ожидалась ErrCodeTaken", err)
	}

	if got, _ := s.Lookup("abc"); got != "https://first.example" {
		t.Fatalf("занятый код перезаписан: %q", got)
	}
}

func TestLookupMissing(t *testing.T) {
	if _, ok := New().Lookup("nope"); ok {
		t.Fatal("Lookup: несуществующий код найден")
	}
}

func TestConcurrentSaveSameCodeHasSingleWinner(t *testing.T) {
	const workers = 64

	s := New()
	start := make(chan struct{})
	errs := make(chan error, workers)
	urls := make([]string, workers)
	var wg sync.WaitGroup

	for i := 0; i < workers; i++ {
		urls[i] = fmt.Sprintf("https://example.com/%d", i)
		wg.Add(1)
		go func(url string) {
			defer wg.Done()
			<-start
			errs <- s.Save("shared", url)
		}(urls[i])
	}

	close(start)
	wg.Wait()
	close(errs)

	successes := 0
	collisions := 0
	for err := range errs {
		switch {
		case err == nil:
			successes++
		case errors.Is(err, ErrCodeTaken):
			collisions++
		default:
			t.Fatalf("неожиданная ошибка Save: %v", err)
		}
	}

	if successes != 1 {
		t.Fatalf("успешных сохранений = %d, ожидалось 1", successes)
	}
	if collisions != workers-1 {
		t.Fatalf("конфликтов = %d, ожидалось %d", collisions, workers-1)
	}

	got, ok := s.Lookup("shared")
	if !ok {
		t.Fatal("после конкурентного Save код не найден")
	}
	found := false
	for _, url := range urls {
		if got == url {
			found = true
			break
		}
	}
	if !found {
		t.Fatalf("сохранён неизвестный URL: %q", got)
	}
}
}
