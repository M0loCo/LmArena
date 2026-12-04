// Package storage хранит соответствие короткого кода и исходной ссылки.
//
// Интерфейс, ошибка и сигнатура New() — часть контракта практики.
// Менять их нельзя: против них компилируется тест, который приходит
// из пайплайна курса.
package storage

import "errors"

// ErrCodeTaken возвращается, если код уже занят другой ссылкой.
var ErrCodeTaken = errors.New("code already taken")

// Storage — хранилище ссылок.
type Storage interface {
	// Save сохраняет ссылку под кодом.
	// Проверить, что код свободен, и записать нужно одной неделимой операцией.
	Save(code, url string) error

	// Lookup возвращает ссылку по коду.
	Lookup(code string) (url string, ok bool)
}

// New создаёт хранилище в памяти.
//
// TODO: вернуть реализацию Storage. Она должна выдерживать параллельные
// вызовы: net/http обрабатывает каждый запрос в отдельной горутине.
func New() Storage {
	panic("storage.New: не реализовано")
}
