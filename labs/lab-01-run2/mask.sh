#!/usr/bin/env bash
# mask.sh: filter for terminal recordings. Hides account IDs, resource IDs, IPs and SSM session IDs.
sed -u -E \
  -e 's/\b[0-9]{12}\b/XXXXXXXXXXXX/g' \
  -e 's/\b(i|sg|ami|vol|eni|subnet|vpc|rtb|igw)-[0-9a-f]{8,17}\b/\1-xxxxxxxx/g' \
  -e 's/\b([0-9]{1,3}\.){3}[0-9]{1,3}\b/x.x.x.x/g' \
  -e 's/\b(ec2|ip)-[0-9]+-[0-9]+-[0-9]+-[0-9]+\b/\1-x-x-x-x/g' \
  -e 's/\b[A-Za-z0-9_.@+=-]+-[0-9a-f]{17,}\b/session-xxxxxxxx/g' \
  -e 's/(SessionId|sessionId): *[A-Za-z0-9_.@+=-]+/\1: session-xxxxxxxx/g' \
  -e 's#/home/[a-z0-9_-]+/#~/#g' \
  -e 's/(--profile) +[A-Za-z0-9_.-]+/\1 lab/g' \
  -e 's/(profile) [A-Za-z0-9_.-]+,/\1 lab,/g'
