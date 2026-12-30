class SnipeitCacheEntry {
    [DateTime]$ExpiresAt
    [object]$Value

    SnipeitCacheEntry([object]$value, [int]$ttlSeconds) {
        $this.Value = $value
        $this.ExpiresAt = [DateTime]::UtcNow.AddSeconds($ttlSeconds)
    }

    [bool] IsExpired() {
        return [DateTime]::UtcNow -ge $this.ExpiresAt
    }
}

class SnipeitCache {
    static [hashtable]$Store = [hashtable]::Synchronized(@{})
    hidden static [System.Collections.Generic.LinkedList[string]]$InsertionOrder = [System.Collections.Generic.LinkedList[string]]::new()
    hidden static [System.Collections.Generic.Dictionary[string, System.Collections.Generic.LinkedListNode[string]]]$OrderNodes = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.LinkedListNode[string]]]::new([System.StringComparer]::OrdinalIgnoreCase)
    hidden static [long]$Generation = 0
    static [int]$MaxCapacity = 500

    hidden static [void] RemoveKeyUnsafe([string]$key) {
        if ([SnipeitCache]::Store.ContainsKey($key)) {
            [SnipeitCache]::Store.Remove($key)
        }
        if ([SnipeitCache]::OrderNodes.ContainsKey($key)) {
            $node = [SnipeitCache]::OrderNodes[$key]
            if ($null -ne $node -and [object]::ReferenceEquals($node.List, [SnipeitCache]::InsertionOrder)) {
                [SnipeitCache]::InsertionOrder.Remove($node)
            }
            [void][SnipeitCache]::OrderNodes.Remove($key)
        }
    }

    hidden static [void] SetEntryUnsafe([string]$key, [SnipeitCacheEntry]$entry) {
        [SnipeitCache]::RemoveKeyUnsafe($key)
        [SnipeitCache]::Store[$key] = $entry
        $newNode = [SnipeitCache]::InsertionOrder.AddLast($key)
        [SnipeitCache]::OrderNodes[$key] = $newNode
    }

    static [void] PruneExpired() {
        $keysToRemove = [System.Collections.Generic.List[string]]::new()
        [System.Threading.Monitor]::Enter([SnipeitCache]::Store.SyncRoot)
        try {
            $now = [DateTime]::UtcNow
            foreach ($key in [SnipeitCache]::Store.Keys) {
                $entry = [SnipeitCache]::Store[$key]
                if ($null -eq $entry -or ($now -ge $entry.ExpiresAt)) {
                    $keysToRemove.Add($key)
                }
            }
            foreach ($k in $keysToRemove) {
                [SnipeitCache]::RemoveKeyUnsafe($k)
            }

            if ([SnipeitCache]::MaxCapacity -le 0) {
                [SnipeitCache]::Generation++
                [SnipeitCache]::Store.Clear()
                [SnipeitCache]::InsertionOrder.Clear()
                [SnipeitCache]::OrderNodes.Clear()
                return
            }

            while ([SnipeitCache]::Store.Count -gt [SnipeitCache]::MaxCapacity) {
                if ([SnipeitCache]::InsertionOrder.Count -gt 0) {
                    $oldestNode = [SnipeitCache]::InsertionOrder.First
                    $oldestKey = $oldestNode.Value
                    [SnipeitCache]::InsertionOrder.RemoveFirst()
                    [void][SnipeitCache]::OrderNodes.Remove($oldestKey)
                    if ([SnipeitCache]::Store.ContainsKey($oldestKey)) {
                        [SnipeitCache]::Store.Remove($oldestKey)
                    }
                }
                else {
                    $fallbackKey = $null
                    foreach ($k in [SnipeitCache]::Store.Keys) {
                        $fallbackKey = $k
                        break
                    }
                    if ($null -eq $fallbackKey) {
                        break
                    }
                    [SnipeitCache]::RemoveKeyUnsafe($fallbackKey)
                }
            }
        }
        finally {
            [System.Threading.Monitor]::Exit([SnipeitCache]::Store.SyncRoot)
        }
    }

    static [object] TryGetValue([string]$key) {
        [System.Threading.Monitor]::Enter([SnipeitCache]::Store.SyncRoot)
        try {
            if ([SnipeitCache]::MaxCapacity -le 0) {
                return $null
            }
            $entry = [SnipeitCache]::Store[$key]
            if ($null -ne $entry -and ([DateTime]::UtcNow -lt $entry.ExpiresAt)) {
                return $entry.Value
            }
            return $null
        }
        finally {
            [System.Threading.Monitor]::Exit([SnipeitCache]::Store.SyncRoot)
        }
    }

    static [object] GetOrAdd([string]$key, [int]$ttlSeconds, [scriptblock]$factory) {
        $startGeneration = 0L
        $bypassCache = $false

        [System.Threading.Monitor]::Enter([SnipeitCache]::Store.SyncRoot)
        try {
            $startGeneration = [SnipeitCache]::Generation
            if ([SnipeitCache]::MaxCapacity -le 0) {
                [SnipeitCache]::Generation++
                [SnipeitCache]::Store.Clear()
                [SnipeitCache]::InsertionOrder.Clear()
                [SnipeitCache]::OrderNodes.Clear()
                $bypassCache = $true
            }
            elseif ([SnipeitCache]::Store.ContainsKey($key)) {
                $entry = [SnipeitCache]::Store[$key]
                if ($null -ne $entry -and ([DateTime]::UtcNow -lt $entry.ExpiresAt)) {
                    return $entry.Value
                }
            }
        }
        finally {
            [System.Threading.Monitor]::Exit([SnipeitCache]::Store.SyncRoot)
        }

        $val = & $factory
        if ($bypassCache) {
            if ($null -eq $val) {
                return $null
            }
            return $val
        }

        [System.Threading.Monitor]::Enter([SnipeitCache]::Store.SyncRoot)
        try {
            if ($null -eq $val) {
                if ([SnipeitCache]::Generation -eq $startGeneration -and [SnipeitCache]::Store.ContainsKey($key)) {
                    $existingEntry = [SnipeitCache]::Store[$key]
                    if ($null -eq $existingEntry -or ([DateTime]::UtcNow -ge $existingEntry.ExpiresAt)) {
                        [SnipeitCache]::RemoveKeyUnsafe($key)
                    }
                }
                return $null
            }
            if ([SnipeitCache]::MaxCapacity -le 0) {
                [SnipeitCache]::Generation++
                [SnipeitCache]::Store.Clear()
                [SnipeitCache]::InsertionOrder.Clear()
                [SnipeitCache]::OrderNodes.Clear()
                return $val
            }
            if ([SnipeitCache]::Generation -ne $startGeneration) {
                return $val
            }
            if ([SnipeitCache]::Store.ContainsKey($key)) {
                $existingEntry = [SnipeitCache]::Store[$key]
                if ($null -ne $existingEntry -and ([DateTime]::UtcNow -lt $existingEntry.ExpiresAt)) {
                    return $existingEntry.Value
                }
                [SnipeitCache]::RemoveKeyUnsafe($key)
            }
            if ([SnipeitCache]::Store.Count -ge [SnipeitCache]::MaxCapacity) {
                [SnipeitCache]::PruneExpired()
                while ([SnipeitCache]::Store.Count -ge [SnipeitCache]::MaxCapacity) {
                    if ([SnipeitCache]::InsertionOrder.Count -gt 0) {
                        $oldestKey = [SnipeitCache]::InsertionOrder.First.Value
                        [SnipeitCache]::RemoveKeyUnsafe($oldestKey)
                    }
                    else {
                        $fallbackKey = $null
                        foreach ($k in [SnipeitCache]::Store.Keys) {
                            $fallbackKey = $k
                            break
                        }
                        if ($null -eq $fallbackKey) {
                            break
                        }
                        [SnipeitCache]::RemoveKeyUnsafe($fallbackKey)
                    }
                }
            }
            [SnipeitCache]::SetEntryUnsafe($key, [SnipeitCacheEntry]::new($val, $ttlSeconds))
            return $val
        }
        finally {
            [System.Threading.Monitor]::Exit([SnipeitCache]::Store.SyncRoot)
        }
    }

    static [void] Remove([string]$key) {
        [System.Threading.Monitor]::Enter([SnipeitCache]::Store.SyncRoot)
        try {
            [SnipeitCache]::Generation++
            [SnipeitCache]::RemoveKeyUnsafe($key)
        }
        finally {
            [System.Threading.Monitor]::Exit([SnipeitCache]::Store.SyncRoot)
        }
    }

    static [void] Clear() {
        [System.Threading.Monitor]::Enter([SnipeitCache]::Store.SyncRoot)
        try {
            [SnipeitCache]::Generation++
            [SnipeitCache]::Store.Clear()
            [SnipeitCache]::InsertionOrder.Clear()
            [SnipeitCache]::OrderNodes.Clear()
        }
        finally {
            [System.Threading.Monitor]::Exit([SnipeitCache]::Store.SyncRoot)
        }
    }
}
