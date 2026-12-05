#!/bin/sh
set -eu

compose_file=$1
rails_service=$2
expected_ruby=$(cat .ruby-version)

if [ -z "$expected_ruby" ]; then
    printf '%s\n' '.ruby-version must specify a Ruby version' >&2
    exit 1
fi

rails_ruby_version() {
    docker-compose -f "$compose_file" exec -T "$rails_service" ruby -e 'print RUBY_VERSION'
}

running_ruby=$(rails_ruby_version)
if [ "$running_ruby" = "$expected_ruby" ]; then
    exit 0
fi

printf 'Rebuilding %s for Ruby %s\n' "$rails_service" "$expected_ruby"
docker-compose -f "$compose_file" build --build-arg "RUBY_VERSION=$expected_ruby" "$rails_service"
docker-compose -f "$compose_file" up -d --no-deps --force-recreate "$rails_service"

running_ruby=$(rails_ruby_version)
if [ "$running_ruby" != "$expected_ruby" ]; then
    printf '%s is running Ruby %s, expected %s\n' "$rails_service" "$running_ruby" "$expected_ruby" >&2
    exit 1
fi
