




package broker

import (
	"context"
	"fmt"
	"time"

	"github.com/twmb/franz-go/pkg/kgo"
)


type Client struct {
	cl *kgo.Client
}



func New(brokers []string, topic string) (*Client, error) {
	cl, err := kgo.NewClient(
		kgo.SeedBrokers(brokers...),
		kgo.DefaultProduceTopic(topic),
		kgo.AllowAutoTopicCreation(),
		kgo.RequiredAcks(kgo.AllISRAcks()),
		kgo.ProducerLinger(0),




		kgo.MaxBufferedRecords(1),
		kgo.RecordDeliveryTimeout(10*time.Second),
	)
	if err != nil {
		return nil, fmt.Errorf("клиент брокера: %w", err)
	}
	return &Client{cl: cl}, nil
}








func (c *Client) Publish(ctx context.Context, key string, value []byte) error {
	rec := &kgo.Record{Key: []byte(key), Value: value}
	done := make(chan error, 1)


	c.cl.Produce(ctx, rec, func(_ *kgo.Record, err error) { done <- err })
	select {
	case err := <-done:
		if err != nil {
			return fmt.Errorf("публикация: %w", err)
		}
		return nil
	case <-ctx.Done():
		return fmt.Errorf("публикация: подтверждения нет: %w", ctx.Err())
	}
}


func (c *Client) Close() {
	c.cl.Close()
}
