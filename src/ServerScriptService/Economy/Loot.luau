-- Loot: rolls loot tables (Defs/LootTables) into rewards and applies rewards through a transaction.
-- Rewards: { currencies = { [id] = n }, stacks = { [id] = n }, items = { itemId, ... } }.
-- Rolling happens only on the server, with a server-side Random.
local L = {}

-- Weighted pick of one entry.
function L.pick(entries, rng: Random)
	local total = 0
	for _, e in entries do
		total += e.weight
	end
	local r = rng:NextNumber() * total
	for _, e in entries do
		r -= e.weight
		if r < 0 then
			return e
		end
	end
	return entries[#entries]
end

function L.roll(def, rng: Random)
	local out = { currencies = {}, stacks = {}, items = {} }
	for _, pool in def.pools do
		for _ = 1, pool.rolls do
			local e = L.pick(pool.entries, rng)
			if e.currency then
				out.currencies[e.currency] = (out.currencies[e.currency] or 0) + rng:NextInteger(e.min, e.max)
			elseif e.stack then
				out.stacks[e.stack] = (out.stacks[e.stack] or 0) + rng:NextInteger(e.min, e.max)
			elseif e.item then
				table.insert(out.items, e.item)
			end
		end
	end
	return out
end

function L.isEmpty(rewards): boolean
	return next(rewards.currencies) == nil and next(rewards.stacks) == nil and #rewards.items == 0
end

-- Queue the rewards on a transaction (see Transactions). Unique items roll their own modifiers.
function L.apply(tx, profile, rewards, origin: string)
	for id, n in rewards.currencies do
		tx:currency(profile, id, n)
	end
	for id, n in rewards.stacks do
		tx:stack(profile, id, n)
	end
	for _, id in rewards.items do
		tx:grant(profile, id, { origin = origin })
	end
end

return L
