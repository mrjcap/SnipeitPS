<#
.SYNOPSIS
Lazily compiles and returns the internal C# hot-path accelerator type.

.DESCRIPTION
Compiles SnipeitPSInternal.FastRuntime once per process using C# 5 syntax compatible with both
Windows PowerShell 5.1 (.NET Framework 4.8) and PowerShell 7+. Compilation is deferred until
the configured batch-size or call-count threshold is reached so module import and single-shot
scripts incur zero compiler overhead. Returns $null when disabled via SNIPEITPS_DISABLE_ACCELERATOR
or when compilation is unavailable in the host environment.

.PARAMETER ItemCount
Optional batch size for the current operation. Triggers immediate compilation when greater than
or equal to $script:SnipeitAcceleratorBatchSize.

.PARAMETER Force
Forces compilation immediately regardless of warmup thresholds unless explicitly disabled.
#>
function Get-SnipeitFastRuntime {
    [CmdletBinding()]
    [OutputType([type])]
    param(
        [Parameter(Mandatory = $false)]
        [int]$ItemCount = 0,

        [Parameter(Mandatory = $false)]
        [switch]$Force
    )

    if (-not $script:SnipeitAcceleratorEnabled -or [System.Environment]::GetEnvironmentVariable('SNIPEITPS_DISABLE_ACCELERATOR') -eq '1') {
        return $null
    }

    if ($null -ne $script:SnipeitFastRuntimeType) {
        return $script:SnipeitFastRuntimeType
    }

    if ($script:SnipeitFastRuntimeFailed) {
        return $null
    }

    $existingType = 'SnipeitPSInternal.FastRuntime' -as [type]
    if ($null -ne $existingType) {
        $script:SnipeitFastRuntimeType = $existingType
        return $existingType
    }

    if (-not $Force) {
        $script:SnipeitAcceleratorCallCount++
        $batchThreshold = if ($script:SnipeitAcceleratorBatchSize -gt 0) { $script:SnipeitAcceleratorBatchSize } else { 64 }
        $warmupCalls = if ($script:SnipeitAcceleratorWarmupCalls -gt 0) { $script:SnipeitAcceleratorWarmupCalls } else { 250 }
        if ($ItemCount -lt $batchThreshold -and $script:SnipeitAcceleratorCallCount -lt $warmupCalls) {
            return $null
        }
    }

    $source = @'
using System;
using System.Collections;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
using System.Management.Automation;
using System.Net;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security;
using System.Security.Cryptography;
using System.Threading;
using System.Text;

namespace SnipeitPSInternal
{
    public sealed class CompletionIndex
    {
        public readonly string[] Ids;
        public readonly string[] Names;
        public readonly string[] Extras;
        public readonly CompletionResult[] Results;
        public readonly int Count;

        public CompletionIndex(string[] ids, string[] names, string[] extras, CompletionResult[] results)
        {
            Ids = ids;
            Names = names;
            Extras = extras;
            Results = results;
            Count = ids.Length;
        }
    }

    internal sealed class CachedCompletionEntry
    {
        public readonly string Schema;
        public readonly CompletionIndex Index;

        public CachedCompletionEntry(string schema, CompletionIndex index)
        {
            Schema = schema;
            Index = index;
        }
    }

    public static class FastRuntime
    {
        private static readonly char[] WildcardChars = new char[] { '*', '?', '[', ']', '`' };
        private const string HexUpper = "0123456789ABCDEF";
        private const string HexLower = "0123456789abcdef";
        private static readonly ConcurrentDictionary<string, string> UrlScopeCache =
            new ConcurrentDictionary<string, string>(StringComparer.Ordinal);
        private static readonly ConditionalWeakTable<SecureString, string> SecureFingerprintCache =
            new ConditionalWeakTable<SecureString, string>();
        private static readonly object SecureFingerprintLock = new object();
        private static readonly object CompletionIndexLock = new object();
        private static ConditionalWeakTable<object, CachedCompletionEntry> _completionIndexCache =
            new ConditionalWeakTable<object, CachedCompletionEntry>();

        [ThreadStatic]
        private static SHA256 _threadSha;

        public static void ClearScopeCaches()
        {
            UrlScopeCache.Clear();
            lock (CompletionIndexLock)
            {
                _completionIndexCache = new ConditionalWeakTable<object, CachedCompletionEntry>();
            }
        }

        public static object TryGetPooledWebSession(
            string origin,
            string basePath,
            string token,
            ThreadLocal<Dictionary<string, object>> pool)
        {
            Dictionary<string, object> dict = pool.Value;
            if (dict == null || dict.Count == 0)
            {
                return null;
            }
            string fp = ComputeSha256(token, HexUpper);
            string normBasePath = basePath ?? string.Empty;
            string scopeKey = origin.ToLowerInvariant() + "|" + normBasePath + "|" + fp;
            object ws;
            if (dict.TryGetValue(scopeKey, out ws))
            {
                return ws;
            }
            return null;
        }

        public static List<CompletionResult> CompleteFromItems(
            IList items,
            string schemaKey,
            string extraProp,
            string labelProp,
            string labelFormat,
            string wordToComplete)
        {
            if (items == null || items.Count == 0)
            {
                return new List<CompletionResult>();
            }
            ConditionalWeakTable<object, CachedCompletionEntry> table = _completionIndexCache;
            CachedCompletionEntry entry;
            if (!table.TryGetValue(items, out entry) ||
                entry == null ||
                entry.Schema != schemaKey ||
                entry.Index.Count != items.Count)
            {
                CompletionIndex built = BuildCompletionIndex(items, extraProp, labelProp, labelFormat);
                CachedCompletionEntry created = new CachedCompletionEntry(schemaKey, built);
                lock (CompletionIndexLock)
                {
                    table = _completionIndexCache;
                    CachedCompletionEntry existing;
                    if (table.TryGetValue(items, out existing) &&
                        existing != null &&
                        existing.Schema == schemaKey &&
                        existing.Index.Count == items.Count)
                    {
                        entry = existing;
                    }
                    else
                    {
                        table.Remove(items);
                        table.Add(items, created);
                        entry = created;
                    }
                }
            }
            return FilterCompletionIndex(entry.Index, wordToComplete);
        }

        public static string ComputeUrlScope(string rawUrl, int maxEntries)
        {
            if (string.IsNullOrWhiteSpace(rawUrl))
            {
                return "default";
            }
            string cached;
            if (UrlScopeCache.TryGetValue(rawUrl, out cached))
            {
                return cached;
            }
            string trimmed = rawUrl.Trim();
            Uri parsedUri;
            string computed;
            if (Uri.TryCreate(trimmed, UriKind.Absolute, out parsedUri))
            {
                string origin = parsedUri.Scheme.ToLowerInvariant() + "://" + parsedUri.Authority.ToLowerInvariant();
                string pathPart = parsedUri.AbsolutePath.TrimEnd('/');
                string canonical = origin + pathPart + parsedUri.Query;
                computed = origin + "|" + ComputeSha256(canonical, HexLower);
            }
            else
            {
                string fallback = trimmed.TrimEnd('/');
                computed = "raw|" + ComputeSha256(fallback, HexLower);
            }
            if (maxEntries > 0)
            {
                if (UrlScopeCache.Count >= maxEntries)
                {
                    UrlScopeCache.Clear();
                }
                UrlScopeCache.TryAdd(rawUrl, computed);
            }
            return computed;
        }

        public static string ComputeCredentialFingerprint(object tokenSource)
        {
            if (tokenSource == null)
            {
                return "anon";
            }
            PSObject pso = tokenSource as PSObject;
            if (pso != null && pso.BaseObject != null)
            {
                tokenSource = pso.BaseObject;
            }
            SecureString sec = tokenSource as SecureString;
            if (sec != null)
            {
                if (sec.Length == 0)
                {
                    return "anon";
                }
                bool isReadOnly = sec.IsReadOnly();
                if (isReadOnly)
                {
                    string cached;
                    if (SecureFingerprintCache.TryGetValue(sec, out cached))
                    {
                        return cached;
                    }
                }
                string fp = Sha256SecureStringHexLower(sec);
                if (isReadOnly)
                {
                    lock (SecureFingerprintLock)
                    {
                        string existing;
                        if (!SecureFingerprintCache.TryGetValue(sec, out existing))
                        {
                            SecureFingerprintCache.Add(sec, fp);
                        }
                    }
                }
                return fp;
            }
            string plain = Convert.ToString(tokenSource, CultureInfo.InvariantCulture);
            if (string.IsNullOrWhiteSpace(plain))
            {
                return "anon";
            }
            return ComputeSha256(plain, HexLower);
        }

        public static string ComputeCacheScope(string rawUrl, object tokenSource, int maxUrlEntries)
        {
            return ComputeUrlScope(rawUrl, maxUrlEntries) + "|" + ComputeCredentialFingerprint(tokenSource);
        }

        private static string ComputeSha256(string value, string alphabet)
        {
            SHA256 sha = _threadSha;
            if (sha == null)
            {
                sha = SHA256.Create();
                _threadSha = sha;
            }
            byte[] bytes = Encoding.UTF8.GetBytes(value ?? string.Empty);
            try
            {
                byte[] hash = sha.ComputeHash(bytes);
                char[] chars = new char[hash.Length * 2];
                for (int i = 0; i < hash.Length; i++)
                {
                    int b = hash[i];
                    chars[i * 2] = alphabet[b >> 4];
                    chars[i * 2 + 1] = alphabet[b & 0xF];
                }
                return new string(chars);
            }
            finally
            {
                Array.Clear(bytes, 0, bytes.Length);
            }
        }

        public static string Sha256HexUpper(string value)
        {
            return ComputeSha256(value, HexUpper);
        }

        public static string Sha256HexLower(string value)
        {
            return ComputeSha256(value, HexLower);
        }

        public static string Sha256SecureStringHexLower(SecureString secret)
        {
            if (secret == null || secret.Length == 0)
            {
                return "anon";
            }
            IntPtr bstr = IntPtr.Zero;
            try
            {
                bstr = Marshal.SecureStringToBSTR(secret);
                string plain = Marshal.PtrToStringBSTR(bstr);
                if (string.IsNullOrWhiteSpace(plain))
                {
                    return "anon";
                }
                return ComputeSha256(plain, HexLower);
            }
            finally
            {
                if (bstr != IntPtr.Zero)
                {
                    Marshal.ZeroFreeBSTR(bstr);
                }
            }
        }

        public static void TagRows(object[] rows, string typeName)
        {
            if (rows == null || string.IsNullOrEmpty(typeName))
            {
                return;
            }
            for (int i = 0; i < rows.Length; i++)
            {
                PSObject pso = rows[i] as PSObject;
                if (pso != null && !pso.TypeNames.Contains(typeName))
                {
                    pso.TypeNames.Insert(0, typeName);
                }
            }
        }

        public static void TagRowsList(IList rows, string typeName)
        {
            if (rows == null || string.IsNullOrEmpty(typeName))
            {
                return;
            }
            int count = rows.Count;
            for (int i = 0; i < count; i++)
            {
                PSObject pso = rows[i] as PSObject;
                if (pso != null && !pso.TypeNames.Contains(typeName))
                {
                    pso.TypeNames.Insert(0, typeName);
                }
            }
        }

        public static bool AllRowsAreObjects(object[] rows)
        {
            if (rows == null)
            {
                return true;
            }
            for (int i = 0; i < rows.Length; i++)
            {
                object row = rows[i];
                if (row == null)
                {
                    return false;
                }
                if (row is IDictionary || row is PSCustomObject)
                {
                    continue;
                }
                PSObject pso = row as PSObject;
                if (pso != null && (pso.BaseObject is PSCustomObject || pso.BaseObject is IDictionary))
                {
                    continue;
                }
                return false;
            }
            return true;
        }

        public static string BuildQueryString(IDictionary input)
        {
            if (input == null || input.Count == 0)
            {
                return string.Empty;
            }
            StringBuilder sb = new StringBuilder(128);
            bool first = true;
            foreach (DictionaryEntry entry in input)
            {
                object val = entry.Value;
                if (val == null)
                {
                    continue;
                }
                PSObject psoVal = val as PSObject;
                if (psoVal != null && psoVal.BaseObject != null)
                {
                    val = psoVal.BaseObject;
                }
                string encodedKey = WebUtility.UrlEncode(Convert.ToString(entry.Key, CultureInfo.InvariantCulture));
                string strVal = val as string;
                IEnumerable enumerable = (strVal == null) ? (val as IEnumerable) : null;
                if (enumerable != null)
                {
                    foreach (object rawItem in enumerable)
                    {
                        if (rawItem == null)
                        {
                            continue;
                        }
                        object item = rawItem;
                        PSObject psoItem = item as PSObject;
                        if (psoItem != null && psoItem.BaseObject != null)
                        {
                            item = psoItem.BaseObject;
                        }
                        if (first)
                        {
                            sb.Append('?');
                            first = false;
                        }
                        else
                        {
                            sb.Append('&');
                        }
                        sb.Append(encodedKey).Append("%5B%5D=").Append(WebUtility.UrlEncode(Convert.ToString(item, CultureInfo.InvariantCulture)));
                    }
                }
                else if (val is bool)
                {
                    if (first)
                    {
                        sb.Append('?');
                        first = false;
                    }
                    else
                    {
                        sb.Append('&');
                    }
                    sb.Append(encodedKey).Append('=').Append(((bool)val) ? "true" : "false");
                }
                else
                {
                    if (first)
                    {
                        sb.Append('?');
                        first = false;
                    }
                    else
                    {
                        sb.Append('&');
                    }
                    sb.Append(encodedKey).Append('=').Append(WebUtility.UrlEncode(Convert.ToString(val, CultureInfo.InvariantCulture)));
                }
            }
            return sb.ToString();
        }

        private static string ReadPropertyString(object obj, string propName)
        {
            if (obj == null)
            {
                return string.Empty;
            }
            IDictionary dict = obj as IDictionary;
            if (dict != null)
            {
                if (dict.Contains(propName))
                {
                    object dv = dict[propName];
                    return dv != null ? Convert.ToString(dv, CultureInfo.InvariantCulture) : string.Empty;
                }
                return string.Empty;
            }
            PSObject pso = PSObject.AsPSObject(obj);
            PSPropertyInfo pi = pso.Properties[propName];
            if (pi != null && pi.Value != null)
            {
                return Convert.ToString(pi.Value, CultureInfo.InvariantCulture);
            }
            return string.Empty;
        }

        public static CompletionIndex BuildCompletionIndex(IList items, string extraProp, string labelProp, string labelFormat)
        {
            if (items == null)
            {
                return new CompletionIndex(new string[0], new string[0], null, new CompletionResult[0]);
            }
            int n = items.Count;
            string[] ids = new string[n];
            string[] names = new string[n];
            bool hasExtra = !string.IsNullOrEmpty(extraProp);
            bool hasLabel = !string.IsNullOrEmpty(labelProp);
            string[] extras = hasExtra ? new string[n] : null;
            CompletionResult[] results = new CompletionResult[n];

            for (int i = 0; i < n; i++)
            {
                object obj = items[i];
                string id = ReadPropertyString(obj, "id");
                string name = ReadPropertyString(obj, "name");
                string label = name;
                if (hasExtra)
                {
                    extras[i] = ReadPropertyString(obj, extraProp);
                }
                if (hasLabel)
                {
                    string lbVal = ReadPropertyString(obj, labelProp);
                    if (lbVal.Length > 0)
                    {
                        label = string.Format(labelFormat, name, lbVal);
                    }
                }
                ids[i] = id;
                names[i] = name;
                results[i] = new CompletionResult(
                    id,
                    id + " (" + label + ")",
                    CompletionResultType.ParameterValue,
                    label + " (ID: " + id + ")");
            }
            return new CompletionIndex(ids, names, extras, results);
        }

        public static List<CompletionResult> FilterCompletionIndex(CompletionIndex index, string word)
        {
            List<CompletionResult> results = new List<CompletionResult>(32);
            if (index == null || index.Count == 0)
            {
                return results;
            }
            string w = word ?? string.Empty;
            string[] ids = index.Ids;
            string[] names = index.Names;
            string[] extras = index.Extras;
            CompletionResult[] cached = index.Results;
            int n = index.Count;

            if (w.Length == 0)
            {
                results.Capacity = n;
                for (int i = 0; i < n; i++)
                {
                    results.Add(cached[i]);
                }
                return results;
            }

            if (w.IndexOfAny(WildcardChars) < 0)
            {
                for (int i = 0; i < n; i++)
                {
                    if (names[i].IndexOf(w, StringComparison.OrdinalIgnoreCase) >= 0 ||
                        ids[i].StartsWith(w, StringComparison.OrdinalIgnoreCase) ||
                        (extras != null && extras[i].IndexOf(w, StringComparison.OrdinalIgnoreCase) >= 0))
                    {
                        results.Add(cached[i]);
                    }
                }
            }
            else
            {
                WildcardPattern pName = new WildcardPattern("*" + w + "*", WildcardOptions.IgnoreCase);
                WildcardPattern pId = new WildcardPattern(w + "*", WildcardOptions.IgnoreCase);
                for (int i = 0; i < n; i++)
                {
                    if (pName.IsMatch(names[i]) ||
                        pId.IsMatch(ids[i]) ||
                        (extras != null && pName.IsMatch(extras[i])))
                    {
                        results.Add(cached[i]);
                    }
                }
            }
            return results;
        }

        private static string ToPowerShellString(object value)
        {
            if (value == null)
            {
                return string.Empty;
            }
            string s = value as string;
            if (s != null)
            {
                return s;
            }
            PSObject pso = value as PSObject;
            if (pso != null && pso.BaseObject != null)
            {
                string inner = pso.BaseObject as string;
                if (inner != null)
                {
                    return inner;
                }
            }
            return LanguagePrimitives.ConvertTo<string>(value);
        }

        private static bool TryGetFieldName(object candidate, out string fieldName)
        {
            fieldName = null;
            if (candidate == null)
            {
                return false;
            }
            object unwrapped = candidate;
            PSObject psoCand = candidate as PSObject;
            if (psoCand != null && psoCand.BaseObject != null)
            {
                unwrapped = psoCand.BaseObject;
            }
            IDictionary dict = unwrapped as IDictionary;
            if (dict != null)
            {
                if (dict.Contains("field"))
                {
                    object fv = dict["field"];
                    if (fv != null)
                    {
                        fieldName = ToPowerShellString(fv);
                        return true;
                    }
                }
                return false;
            }
            PSObject pso = PSObject.AsPSObject(candidate);
            PSPropertyInfo pi = pso.Properties["field"];
            if (pi != null && pi.Value != null)
            {
                fieldName = ToPowerShellString(pi.Value);
                return true;
            }
            return false;
        }

        private static object ExtractCustomFieldValue(object cfProp)
        {
            if (cfProp == null)
            {
                return null;
            }
            object unwrapped = cfProp;
            PSObject psoProp = cfProp as PSObject;
            if (psoProp != null && psoProp.BaseObject != null)
            {
                unwrapped = psoProp.BaseObject;
            }
            IDictionary dict = unwrapped as IDictionary;
            if (dict != null)
            {
                return dict.Contains("value") ? dict["value"] : cfProp;
            }
            PSObject pso = PSObject.AsPSObject(cfProp);
            PSPropertyInfo pi = pso.Properties["value"];
            if (pi != null)
            {
                return pi.Value;
            }
            return cfProp;
        }

        public static bool HasCustomFieldDrift(object existingCustomFields, IDictionary desiredCustomFields)
        {
            if (desiredCustomFields == null || desiredCustomFields.Count == 0)
            {
                return false;
            }
            object unwrappedExisting = existingCustomFields;
            if (existingCustomFields != null)
            {
                PSObject psoEx = existingCustomFields as PSObject;
                if (psoEx != null && psoEx.BaseObject != null)
                {
                    unwrappedExisting = psoEx.BaseObject;
                }
            }
            IDictionary existingDict = unwrappedExisting as IDictionary;
            PSObject existingPso = (existingCustomFields != null && existingDict == null) ? PSObject.AsPSObject(existingCustomFields) : null;
            Dictionary<string, object> cfByField = null;

            foreach (DictionaryEntry pair in desiredCustomFields)
            {
                string key = ToPowerShellString(pair.Key);
                object desiredVal = pair.Value;
                object cfProp = null;

                if (existingDict != null)
                {
                    if (existingDict.Contains(key))
                    {
                        cfProp = existingDict[key];
                    }
                }
                else if (existingPso != null)
                {
                    PSPropertyInfo directProp = existingPso.Properties[key];
                    if (directProp != null)
                    {
                        cfProp = directProp.Value;
                    }
                }

                if (cfProp == null && existingCustomFields != null)
                {
                    if (cfByField == null)
                    {
                        cfByField = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase);
                        if (existingDict != null)
                        {
                            foreach (object candidate in existingDict.Values)
                            {
                                string fieldName;
                                if (TryGetFieldName(candidate, out fieldName) && !cfByField.ContainsKey(fieldName))
                                {
                                    cfByField[fieldName] = candidate;
                                }
                            }
                        }
                        else if (existingPso != null)
                        {
                            foreach (PSPropertyInfo prop in existingPso.Properties)
                            {
                                string fieldName;
                                if (TryGetFieldName(prop.Value, out fieldName) && !cfByField.ContainsKey(fieldName))
                                {
                                    cfByField[fieldName] = prop.Value;
                                }
                            }
                        }
                    }

                    object matched;
                    if (cfByField.TryGetValue(key, out matched))
                    {
                        cfProp = matched;
                    }
                }

                object currentVal = ExtractCustomFieldValue(cfProp);
                if (!string.Equals(ToPowerShellString(currentVal), ToPowerShellString(desiredVal), StringComparison.Ordinal))
                {
                    return true;
                }
            }

            return false;
        }
    }
}
'@

    if ($null -eq $script:SnipeitFastRuntimeSyncRoot) {
        $script:SnipeitFastRuntimeSyncRoot = [object]::new()
    }
    [System.Threading.Monitor]::Enter($script:SnipeitFastRuntimeSyncRoot)
    try {
        if ($null -ne $script:SnipeitFastRuntimeType) {
            return $script:SnipeitFastRuntimeType
        }
        $recheck = 'SnipeitPSInternal.FastRuntime' -as [type]
        if ($null -ne $recheck) {
            $script:SnipeitFastRuntimeType = $recheck
            return $recheck
        }
        Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop
        $compiled = 'SnipeitPSInternal.FastRuntime' -as [type]
        if ($null -ne $compiled) {
            $script:SnipeitFastRuntimeType = $compiled
            return $compiled
        }
    }
    catch {
        $existingAfterRace = 'SnipeitPSInternal.FastRuntime' -as [type]
        if ($null -ne $existingAfterRace) {
            $script:SnipeitFastRuntimeType = $existingAfterRace
            return $existingAfterRace
        }
        $script:SnipeitFastRuntimeFailed = $true
        Write-Debug "SnipeitPS accelerator unavailable, using PowerShell fallback: $_"
    }
    finally {
        [System.Threading.Monitor]::Exit($script:SnipeitFastRuntimeSyncRoot)
    }

    return $null
}
