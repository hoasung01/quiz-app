dev:
	@trap 'kill 0' SIGINT; \
	(cd backend && bundle exec rails server -p 3000) & \
	(cd frontend && npm run dev) & \
	wait
