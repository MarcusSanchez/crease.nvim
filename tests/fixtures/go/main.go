package main

import (
	"errors"
	"fmt"
)

// Config says where to listen
// and what to call the service.
type Config struct {
	Addr string
	Name string
}

func check(c Config) error {
	if c.Addr == "" {
		return errors.New("no address")
	} else if c.Name == "" {
		return errors.New("no name")
	} else {
		return nil
	}
}

func main() {
	c := Config{
		Addr: ":8080",
		Name: "fixture",
	}
	if err := check(c); err != nil {
		fmt.Println(err)
	}
}
