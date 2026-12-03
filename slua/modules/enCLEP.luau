--!strict

-- TODO: if listening to own prim UUID on UUID change (see Prim(?)), change to new channel
--[[
TODO: enCLEP relays
check source.region and see if region has a known routing
if so, write the routing data via relay encapsulation protocol that adds a hash of each routing step to encapsulation layer for loopback detection and packet return
]]

local enCLEPTypes = require("@en-framework/types/enCLEPTypes")
local enSNEPTypes = require("@en-framework/types/enSNEPTypes")

local enCHUF = require("@en-framework/enCHUF")

local enDump: typeof(require("@en-framework/enDump"))? -- only required if verbose logging is enabled and inbound event logging is desired
local enListen: typeof(require("@en-framework/enListen"))?
local enSNEP: typeof(require("@en-framework/enSNEP"))?

local enCLEP = {
    _feature = {
        FILTER_TARGET_REGION = true,
        FILTER_TARGET_PRIM = true,
        FILTER_TARGET_SCRIPT = true
    },
    _link = {
        handlers = {}
    },
    _chat = {
        handlers = {}
    },
    _callbacks = {
        log = nil :: (level: number, message: string) -> ()?
    },
    _verbose = false,
    _initstring = "Call enCLEP.Init(...) first",
    _init = false
}
enCLEP.__index = enCLEP

function enCLEP._Log(level: number, message: string)
    if enCLEP._callbacks.log then
        enCLEP._callbacks.log(level, message)
    end
end

function enCLEP._Print(message: string)
    enCLEP._Log(0, message)
end

function enCLEP._Fatal(message: string)
    enCLEP._Log(1, message)
end

function enCLEP._Error(message: string)
    enCLEP._Log(2, message)
end

function enCLEP._Warn(message: string)
    enCLEP._Log(3, message)
end

function enCLEP._Info(message: string)
    enCLEP._Log(4, message)
end

function enCLEP._Debug(message: string)
    enCLEP._Log(5, message)
end

function enCLEP._Trace(message: string)
    enCLEP._Log(6, message)
end

--[[
Initializes enCLEP. Required on script start.
@param _enListen Optional: enListen (only required for chat operations)
@param _enSNEP: Optional: enSNEP (only required for SNEP signing/validation)
@param callback_log Optional: Function to call when a message has been logged (typically you'd pass enConsole.Log here)
@param verbose_logging Optional: Whether to enable verbose trace logs for deep debugging
@param _enDump: Optional: enDump (only required for enListen event verbose logging)
]]
function enCLEP.Init(
    _enListen: typeof(enListen)?,
    _enSNEP: typeof(enSNEP)?,
    callback_log: typeof(enCLEP._callbacks.log),
    verbose_logging: boolean?,
    _enDump: typeof(enDump)?): ()
    enDump = _enDump
    enListen = _enListen
    enSNEP = _enSNEP
    enCLEP._callbacks.log = callback_log
    enCLEP._verbose = verbose_logging or false
    enCLEP._init = true
    enCLEP._Trace(`enCLEP initialized`)
end

function enCLEP._link_message(linknum: number, num: number, message: string, key: uuid|string): any?

    if enCLEP._verbose then
        enCLEP._Trace(`enCLEP._link_message({linknum}, {num}, "{message}", "{key}") ➔ ...`)
    end

    local success, clep = pcall(enCLEP._Unmarshal, message, {prim = ll.GetLinkKey(linknum), link = linknum})
    if not success then
        if enCLEP._verbose then
            enCLEP._Trace(`Dropped CLEP message from link {linknum}: {clep}`)
        end
        return 0x12
    end

    if not clep then return 0x13 end -- silently dropped message

    if not enCLEP._link.handlers[clep.payload.domain] then
        return 0x14
    end -- not listening to this domain

    return enCLEP._link.handlers[clep.payload.domain](clep)
end

function enCLEP._listen(domain: string | number, name: string, key: uuid, data: any): any?
    
    if enCLEP._verbose and enDump then
        enCLEP._Trace(`enCLEP._listen("{domain}", "{name}", "{key}", {enDump.Table(data)}) ➔ ...`)
    end

    -- for listens, enListen does the json decode and passes a raw data value, so we can skip the decode here
    local success, clep = pcall(enCLEP._Unmarshal, data, {prim = key})
    if not success then
        if enCLEP._verbose then
            enCLEP._Trace(`Dropped CLEP message from {key}: {clep}`)
        end
        return 0x10
    end

    if not clep then return 0x11 end -- silently dropped message

    if not enCLEP._chat.handlers[clep.payload.domain] then
        return 0x12
    end -- not listening to this domain

    return enCLEP._chat.handlers[clep.payload.domain](clep)
end

--[[
Starts listening to a CLEP domain via link_message.
@param domain CLEP domain
@param handler_function Function that will be called with inbound CLEP link messages that pass all built-in filters
]]
function enCLEP.ListenLink(domain: string, handler_function: (clep: enCLEPTypes.Message) -> ()): ()
    assert(enCLEP._init, enCLEP._initstring)
    enCLEP._Trace(`enCLEP.ListenLink("{domain}", ...)`)

    if enCLEP._link.handlers[domain] then
        -- update existing handler
        enCLEP._link.handlers[domain] = handler_function
        return
    end

    if next(enCLEP._link.handlers) == nil then
        -- first link listen, subscribe to the link_message event
        LLEvents:on("link_message", enCLEP._link_message)
    end

    enCLEP._link.handlers[domain] = handler_function
end

--[[
Starts listening to a CLEP domain via chat listen.
@param domain CLEP domain
@param owner_only Filters out messages from objects not owned by the same agent (also blocks messages from objects not in the region)
@param handler_function Function that will be called with inbound CLEP chat messages that pass all built-in filters
@param source_uuid Optional: limit listener to specific source UUID
]]
function enCLEP.ListenChat(domain: string, owner_only: boolean, handler_function: (clep: enCLEPTypes.Message) -> (), source_uuid: uuid?): ()
    assert(enCLEP._init, enCLEP._initstring)
    assert(enListen, "enListen not initialized")
    enListen.Open(enCLEP._listen, owner_only, domain, nil, source_uuid)
    enCLEP._chat.handlers[domain] = handler_function

    enCLEP._Trace(`enCLEP.ListenChat("{domain}" ({enCHUF.Channel(domain)}), {owner_only}, ...)`)
end

--[[
Gets a list of all domains listened to via chat.
]]
function enCLEP.GetAllDomainsChat(): {string}
    local out = {}
    for domain, handler in pairs(enCLEP._chat.handlers) do
        out[#out + 1] = domain
    end
    return out
end

--[[
Gets a list of all domains listened to via link_message.
]]
function enCLEP.GetAllDomainsLink(): {string}
    local out = {}
    for domain, handler in pairs(enCLEP._link.handlers) do
        out[#out + 1] = domain
    end
    return out
end

--[[
Stops listening to a CLEP domain via link_message.
@param domain CLEP domain
]]
function enCLEP.ListenRemoveLink(domain: string): ()
    assert(enCLEP._init, enCLEP._initstring)
    assert(enCLEP._link.handlers[domain], `Domain not found: {domain}`)

    enCLEP._Trace(`enCLEP.ListenRemoveLink("{domain}")`)

    enCLEP._link.handlers[domain] = nil

    -- we are no longer listening to any domains, unsubscribe from link_message event
    if next(enCLEP._link.handlers) == nil then
        LLEvents:off("link_message", enCLEP._link_message)
    end
end

--[[
Stops listening to a CLEP domain via chat listen.
@param domain CLEP domain
]]
function enCLEP.ListenRemoveChat(domain: string): ()
    assert(enCLEP._init, enCLEP._initstring)
    assert(enListen, "enListen not initialized")
    assert(enCLEP._chat.handlers[domain], `Domain not found: {domain}`)

    enCLEP._Trace(`enCLEP.ListenRemoveChat("{domain}")`)

    enListen.Close(domain)

    enCLEP._chat.handlers[domain] = nil
end

--[[
Stops listening to ALL CLEP domains via link_message.
]]
function enCLEP.ListenRemoveLinkAll(): ()
    if next(enCLEP._link.handlers) then return end

    LLEvents:off("link_message", enCLEP._link_message)

    for domain in pairs(enCLEP._link.handlers) do
        enCLEP._link.handlers[domain] = nil
    end
end

--[[
Stops listening to ALL CLEP domains via chat listen.
]]
function enCLEP.ListenRemoveChatAll(): ()
    assert(enListen, "enListen not initialized")
    if next(enCLEP._chat.handlers) then return end

    for domain in pairs(enCLEP._chat.handlers) do
        enListen.Close(domain)
        enCLEP._chat.handlers[domain] = nil
    end
end

--[[
Enables or disables a filter. By default, filters are enabled, but may be disabled for use by relays and diagnostic tools.
@param filter Either "target.region", "target.prim", or "target.script"
@param enable true to enable, false to disable
]]
function enCLEP.EnableFilter(
    filter: string,
    enable: boolean
): ()
    if filter == "target.region" then
        enCLEP._feature.FILTER_TARGET_REGION = enable
    elseif filter == "target.prim" then
        enCLEP._feature.FILTER_TARGET_PRIM = enable
    elseif filter == "target.script" then
        enCLEP._feature.FILTER_TARGET_SCRIPT = enable
    end
end

--[[
Sends a message via CLEP, either via chat or link message, depending on target.
@param key Optional: enSNEP Key to sign the message with
@param target A table of "region" (targets only scripts in named region); "prim" (targets only scripts in identified prim); "root" (targets only scripts in linkset with identified prim as root); "link" (targets only scripts in a prim with this link number); "script" (targets only scripts with this inventory name); and "direct" (only allows non-broadcasted methods for security) options, all optional and combinable
@param domain CLEP domain
@param method CLEP method (array of strings, used for message classification)
@param params Optional: Any data (required for responses, which must return the request's clep.payload.params)
@param id Optional: Force a message UUID (required for responses, which must return the request's clep.payload.id)
@param result Optional: Any data (required for responses, to signal a response)
@param headers Optional: Dictionary of headers to pass with message (note that these are not signed)
@param direct Optional: Throw an error if the resolved target cannot be communicated with directly (enable when transmitting secure data, like authentication keys)
@return Message UUID used for outbound message (can be awaited, though there is no guarantee of a response)
]]
function enCLEP.Send(
    key: enSNEPTypes.RSAKeyPair|enSNEPTypes.HMACKey?,
    target: {
        region: string?,
        prim: uuid?,
        root: uuid?,
        link: number?,
        script: string?
    },
    domain: string,
    method: {string},
    params: any?,
    id: uuid?,
    result: any?,
    headers: {[string]: string}?,
    direct: boolean?
): uuid
    if target.prim == NULL_KEY then
        target.prim = nil -- do not allow passing NULL_KEY as target_prim, because it will not be accepted by anyone
    end

    local func_trace = `enCLEP.Send(domain = "{domain}", method = \{ "{table.concat(method, `", "`)}" \}, id = {tostring(id)}, target = \{ region = "{target.region}", prim = {target.prim}, root = {target.root}, link = {target.link}, script = "{target.script}" \}, params: {typeof(params)}, result: {typeof(result)}...) ➔ `

    local payload = {
        source = {
            region = ll.GetRegionName(),
            prim = ll.GetKey(),
            script = ll.GetScriptName() -- TODO: relays will need to be able to set this themselves, maybe wrap into a separate SendRaw function?
        },
        target = target,
        domain = domain,
        id = id or ll.GenerateKey(),
        method = method,
        params = params,
        result = result,
        utime = os.time()
    }

    -- construct payload part of output
    local output = lljson.slencode(payload, {tight = true})

    local formatted_headers = {}

    if key and enSNEP then
        -- we have a SNEP key, so sign the message
        table.insert(formatted_headers, "SNEP:" .. enSNEP.GenerateSignature(output, key))
    end

    if headers then
        for k, v in pairs(headers) do
            -- we need to strip : out of keys for parsing reasons
            -- we also need to strip \n out of keys and values for parsing reasons
            table.insert(formatted_headers, ll.ReplaceSubString(ll.ReplaceSubString(k, ":", "", 0) .. ":" .. v, "\n", "", 0))
        end
    end

    if #formatted_headers > 0 then
        output = table.concat(formatted_headers, "\n") .. "\n" .. output
    end

    local channel = enCHUF.Channel(payload.domain)

    --[[
    Possible target configurations:

    All listening scripts in this region:
    {}

    All listening scripts in a specific prim in this linkset by link number:
    {link = link_number}

    All listening scripts in a specific prim in any linkset (this opportunistically routes via MessageLinked):
    {prim = prim_uuid}]

    To allow CLEP relays to route your message, add to any above configuration:
    {region = region_name}

    To target a specific script, add to any above configuration:
    {script = script_name}

    Loopback (calls handler function directly):
    {link = LINK_THIS, script = ll.GetScriptName()}
    ]]

    -- loopback
    if target.script and target.script == ll.GetScriptName() and (
        (target.link and target.link == LINK_THIS or target.link == ll.GetLinkNumber())
        or (target.prim and target.prim == ll.GetKey())
    ) then
        enCLEP._link_message(ll.GetLinkNumber(), 0, output, NULL_KEY) -- pass it back in as if it were received as a link_message
        if enCLEP._verbose then
            enCLEP._Trace(`{func_trace} ➔ enCLEP._link_message(...) (loopback)`)
        end
        return payload.id
    end

    -- direct link target
    if target.link then
        -- we are using a link number or LINK_* constant (LINK_SET, LINK_ALL_OTHERS, LINK_ALL_CHILDREN, or LINK_THIS)
        -- use MessageLinked
        ll.MessageLinked(target.link, 0, output, uuid(NULL_KEY) :: uuid)
        if enCLEP._verbose then
            enCLEP._Trace(`{func_trace} ➔ ll.MessageLinked({target.link}, ...)`)
        end
        return payload.id
    end

    -- direct prim target
    if target.prim then
        -- check if it exists in the region
        local link = tonumber(ll.GetObjectDetails(target.prim, {OBJECT_LINK_NUMBER})[1]) -- attempt to get the linknum of the prim within its linkset
        if link then
            -- prim exists in the region
            if ll.GetLinkKey(link) == target.prim then
                -- the UUID of the linknum within our OWN linkset matches the targeted prim's UUID, so it is part of our linkset
                -- use MessageLinked instead of RegionSayTo, since it's faster and RST fails on same-prim messages
                -- if you want to not use link messages at all between prims, force chat for other prims in the same linkset (not same prim) using target.force_chat = true
                ll.MessageLinked(link, 0, output, uuid(NULL_KEY) :: uuid)
                if enCLEP._verbose then
                    enCLEP._Trace(`{func_trace} ➔ ll.MessageLinked({link}, ...)`)
                end
                return payload.id
            end
            -- prim is in some other linkset in the region
            -- use RegionSayTo
            ll.RegionSayTo(target.prim, channel, output)
            if enCLEP._verbose then
                enCLEP._Trace(`{func_trace} ➔ ll.RegionSayTo({target.prim}, {channel}, ...)`)
            end
            return payload.id
        end

        assert(not direct, "enCLEP.Send called to indirect target when direct = true")

        -- prim does not exist in this region
        -- use Shout (can cross region border up to 100m)
        ll.Shout(channel, output)
        if enCLEP._verbose then
            enCLEP._Trace(`{func_trace} ➔ ll.Shout({channel}, ...)`)
        end
        return payload.id
    end
        
    assert(not direct, "enCLEP.Send called to indirect target when direct = true")

    -- no target set
    -- broadcast to all prims in the region
    -- use RegionSay
    ll.RegionSay(channel, output)
    if enCLEP._verbose then
        enCLEP._Trace(`{func_trace} ➔ ll.RegionSay({channel}, ...)`)
    end
    return payload.id
end

--[[
Responds to a message via CLEP, either via chat or link message, depending on the original source.
@param key Optional: enSNEP Key to sign the message with
@param clep enCLEP Message to respond to
@param result Any data
@return Message UUID used for outbound message (can generally be ignored), or nil if no CLEP message is passed in
]]
function enCLEP.Respond(
    key: enSNEPTypes.RSAKeyPair|enSNEPTypes.HMACKey?,
    clep: enCLEPTypes.Message?,
    result: any
): uuid?
    if not clep then return nil end
    return enCLEP.Send(
        key,
        clep.payload.source :: any,
        clep.payload.domain,
        clep.payload.method,
        clep.payload.params,
        clep.payload.id,
        result
    )
end

function enCLEP._MissingElement(path: string, required: string, got: string): ()
    error(`Missing CLEP element {path} as {required} (got {got})`)
end

function enCLEP._Unmarshal(message: any, source: {prim: uuid, link: number?, email: string?, url: string?}): enCLEPTypes.Message?

    -- Inbound message should be a raw string
    if typeof(message) ~= "string" then return nil end
    -- for link messages, they are passed in raw, so we have to decode them ourselves first
    local headers = {}
    local payload_raw = nil :: string?
    local payload = nil :: {
        utime: number,
        source: {
            region: string,
            prim: uuid,
            script: string,
            email: string?,
            url: string?
        },
        target: {
            link: number?,
            region: string?,
            prim: uuid?,
            script: string?
        },
        domain: string,
        id: uuid,
        method: {string},
        params: any?,
        result: any?
    }?

    --[[
    see https://www.latacora.com/blog/2019/07/24/how-not-to-sign-json/ for why headers exist
    ]]

    local sol = 1
    local newline_index = string.find(message, "\n", sol, true)
    local eol = newline_index or #message
    while sol <= #message do
        if string.sub(message, sol, sol) ~= "{" then
            -- this segment of the message is a header line
            local colon_index = string.find(message, ":", sol, true)
            if colon_index == nil then
                enCLEP._Trace(`Received CLEP message with malformatted header: {string.sub(message, sol, eol)}`)
            else
                headers[string.sub(message, sol, colon_index - 1)] = string.sub(message, colon_index + 1, eol)
            end
            sol = eol + 1
            newline_index = string.find(message, "\n", sol, true)
            eol = newline_index or #message
        else
            -- remaining message should be payload
            payload_raw = string.sub(message, sol)
            if not payload_raw then return nil end
            local success
            success, payload = pcall(lljson.sldecode, payload_raw)
            if not success then return nil end
            if typeof(payload) ~= "table" then return nil end
            break
        end
    end

    if payload == nil or payload_raw == nil then return nil end

    --[[
    Check types of all required payload values.
    We check uuids as optionally strings because while enCLEP.Send uses lljson.slencode, the CLEP spec supports lljson.encode as well, which leaves uuids as plain JSON strings.
    ]]
    if typeof(payload.utime) ~= "number" then
        enCLEP._MissingElement("utime", "number", typeof(payload.utime))
    end
    if typeof(payload.source.region) ~= "string" then
        enCLEP._MissingElement("source.region", "string", typeof(payload.source.region))
    end
    if typeof(payload.source.prim) ~= "uuid" and typeof(payload.source.prim) ~= "string" then
        enCLEP._MissingElement("source.prim", "uuid", typeof(payload.source.prim))
    end
    if typeof(payload.source.script) ~= "string" then
        enCLEP._MissingElement("source.script", "string", typeof(payload.source.script))
    end
    if typeof(payload.target) ~= "table" then
        enCLEP._MissingElement("target", "table", typeof(payload.target))
    end
    if typeof(payload.domain) ~= "string" then
        enCLEP._MissingElement("domain", "string", typeof(payload.domain))
    end
    if typeof(payload.id) ~= "uuid" and typeof(payload.id) ~= "string" then
        enCLEP._MissingElement("id", "uuid", typeof(payload.id))
    end

    -- reset payload variable to fix id type
    payload = {
        utime = payload.utime,
        source = payload.source,
        target = payload.target,
        domain = payload.domain,
        id = touuid(payload.id) or NULL_KEY,
        method = payload.method,
        params = payload.params,
        result = payload.result
    }

    if payload.source.prim then
        payload.source.prim = touuid(payload.source.prim) or NULL_KEY -- convert source.prim back to uuid for type safety
    end
    if payload.target.prim then
        payload.target.prim = touuid(payload.target.prim) or NULL_KEY -- convert target.prim back to uuid for type safety
    end

    if payload.source.script == ll.GetScriptName() and source.link == ll.GetLinkNumber() then return nil end -- heard own message

    if enCLEP._feature.FILTER_TARGET_REGION and payload.target.region and payload.target.region ~= ll.GetRegionName() then
        error(`Mismatched CLEP target.region`)
    end
    if enCLEP._feature.FILTER_TARGET_PRIM and payload.target.prim and payload.target.prim ~= ll.GetKey() then
        error(`Mismatched CLEP target.prim`)
    end
    if enCLEP._feature.FILTER_TARGET_SCRIPT and payload.target.script and payload.target.script ~= ll.GetScriptName() then
        error(`Mismatched CLEP target.script`)
    end
    
    local metadata = {source = source}

    if headers.SNEP and enSNEP then
        -- we have a signature to validate
        local success, verification = pcall(enSNEP.Verify, payload_raw :: string, headers.SNEP)
        if success and verification then -- signature verified successfully
            metadata.key_name = verification.key_name
            metadata.hash_algo = verification.hash_algo
            metadata.sign_algo = verification.sign_algo
        elseif not success then
            metadata.key_error = verification
        end
    end

    return enCLEPTypes.NewMessage({metadata = metadata, headers = headers, payload = payload} :: any)
end

return enCLEP
