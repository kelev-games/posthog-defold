-- Convert a numeric RFC 3339 offset without depending on the machine's time zone
-- or the engine's platform-specific range for os.time/os.date.
local month_days = {31,28,31,30,31,30,31,31,30,31,30,31}

local function days_in_month(year, month)
    if month == 2 and year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0) then return 29 end
    return month_days[month]
end

return function(value)
    if type(value) ~= "string" then return nil end
    local year, month, day, hour, minute, second, tail =
        value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[Tt](%d%d):(%d%d):(%d%d)(.*)$")
    if not year then return nil end
    year, month, day = tonumber(year), tonumber(month), tonumber(day)
    hour, minute, second = tonumber(hour), tonumber(minute), tonumber(second)
    if year < 1 or not month_days[month] or day < 1 or day > days_in_month(year, month)
        or hour > 23 or minute > 59 or second > 59 then return nil end

    local fraction = tail:match("^(%.%d+)") or ""
    local zone = tail:sub(#fraction + 1)
    local minutes = hour * 60 + minute
    if zone ~= "Z" and zone ~= "z" then
        local sign, h, m = zone:match("^([+-])(%d%d):(%d%d)$")
        if not sign or tonumber(h) > 23 or tonumber(m) > 59 then return nil end
        local offset = tonumber(h) * 60 + tonumber(m)
        minutes = minutes - (sign == "+" and offset or -offset)
    end
    day = day + math.floor(minutes / 1440)
    if day == 0 then
        month = month - 1
        if month == 0 then year, month = year - 1, 12 end
        day = days_in_month(year, month)
    elseif day > days_in_month(year, month) then
        day, month = 1, month + 1
        if month == 13 then year, month = year + 1, 1 end
    end
    if year < 1 or year > 9999 then return nil end
    return string.format("%04d-%02d-%02dT%02d:%02d:%02d%sZ", year, month, day,
        math.floor(minutes % 1440 / 60), minutes % 60, second, fraction)
end
