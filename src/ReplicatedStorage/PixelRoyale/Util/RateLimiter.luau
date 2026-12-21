-- Token bucket rate limiter, one bucket per key (usually a Player).
-- RateLimiter.new(maxPerSecond, burst?) ; :Check(key) -> boolean ; :Remove(key)
-- Bucket starts full (burst tokens). Each Check spends one token; tokens refill at maxPerSecond.
local RateLimiter = {}
RateLimiter.__index = RateLimiter

function RateLimiter.new(maxPerSecond: number, burst: number?)
	local self = setmetatable({}, RateLimiter)
	self._rate = maxPerSecond
	self._burst = burst or maxPerSecond
	self._buckets = {}
	return self
end

function RateLimiter:Check(key: any): boolean
	local now = os.clock()
	local bucket = self._buckets[key]
	if not bucket then
		bucket = { tokens = self._burst, last = now }
		self._buckets[key] = bucket
	end
	local elapsed = math.max(0, now - bucket.last)
	bucket.last = now
	bucket.tokens = math.min(self._burst, bucket.tokens + elapsed * self._rate)
	if bucket.tokens >= 1 then
		bucket.tokens -= 1
		return true
	end
	return false
end

function RateLimiter:Remove(key: any)
	self._buckets[key] = nil
end

return RateLimiter
