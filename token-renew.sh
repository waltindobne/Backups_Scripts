#!/bin/bash

ORG_NAME=$(ORG_NAME)
THRESHOLD_DATE=$(date -d "+3 months" +%Y-%m-%dT%H:%M:%SZ)

az login --tenant $(TENANT_ID) -u $(ACCOUNT_EMAIL) -p "$(ACCOUNT_PASSWORD)" --allow-no-subscriptions --output none

TOKEN=$(az account get-access-token --resource $(RESOURCE) --query accessToken -o tsv)

echo "🔍 Verificando PATs que expiram em 3 meses!!"
echo "--------------------------------------------------------"

PAT_RESPONSE=$(curl -s -w "\n%{http_code}" -H "Authorization: Bearer $TOKEN" \
  "https://vssps.dev.azure.com/$ORG_NAME/_apis/tokens/pats?api-version=7.1-preview.1")

HTTP_CODE=$(echo "$PAT_RESPONSE" | tail -n1)
PAT_JSON=$(echo "$PAT_RESPONSE" | sed '$d')

if [ "$HTTP_CODE" -ne 200 ]; then
    echo "❌ Erro na API: HTTP $HTTP_CODE"
    echo "📋 Response: $PAT_JSON"
    exit 1
fi

echo "$PAT_JSON" | jq -c '.patTokens[]?' | while read -r pat; do
    if [ -z "$pat" ] || [ "$pat" == "null" ]; then
        continue
    fi
    
    display_name=$(echo "$pat" | jq -r '.displayName // "N/A"')
    valid_to=$(echo "$pat" | jq -r '.validTo // "N/A"')
    authorization_id=$(echo "$pat" | jq -r '.authorizationId // "N/A"')
    scope=$(echo "$pat" | jq -r '.scope // "N/A"')
    target_accounts=$(echo "$pat" | jq -r '.targetAccounts | @json')
    
    if [ "$valid_to" == "N/A" ] || [ "$authorization_id" == "N/A" ]; then
        echo "⚠️  PAT com dados incompletos: $display_name"
        continue
    fi
    
    valid_to_ts=$(date -d "$valid_to" +%s 2>/dev/null || echo 0)
    threshold_ts=$(date -d "$THRESHOLD_DATE" +%s)
    
    if [ "$valid_to_ts" -ne 0 ] && [ "$valid_to_ts" -le "$threshold_ts" ]; then
        echo "⚠️  PAT próximo da expiração:"
        echo "   Nome: $display_name"
        echo "   Expira: $valid_to"
        echo "   ID: $authorization_id"
        
        NEW_EXPIRATION=$(date -d "+1 year" +%Y-%m-%dT23:59:59Z)
        
        echo "   ➕ Nova expiração: $NEW_EXPIRATION"
        echo "   🔄 Renovando..."
        
        JSON_BODY=$(jq -n \
          --arg authId "$authorization_id" \
          --arg displayName "$display_name" \
          --arg validTo "$NEW_EXPIRATION" \
          --arg scope "$scope" \
          --argjson targetAccounts "$target_accounts" \
          '{
            authorizationId: $authId,
            displayName: $displayName,
            validTo: $validTo,
            scope: $scope,
            targetAccounts: $targetAccounts
          }')
        
        RENEW_RESPONSE=$(curl -s -w "\n%{http_code}" -X PUT \
          -H "Authorization: Bearer $TOKEN" \
          -H "Content-Type: application/json" \
          -d "$JSON_BODY" \
          "https://vssps.dev.azure.com/$ORG_NAME/_apis/tokens/pats?api-version=7.1-preview.1")
        
        RENEW_HTTP_CODE=$(echo "$RENEW_RESPONSE" | tail -n1)
        RENEW_BODY=$(echo "$RENEW_RESPONSE" | sed '$d')
        
        if [ "$RENEW_HTTP_CODE" -eq 200 ]; then
            echo "   ✅ Renovado com sucesso!"
        else
            echo "   ❌ Erro na renovação: HTTP $RENEW_HTTP_CODE"
            echo "   📋 Response: $RENEW_BODY"
        fi
        
        echo "--------------------------------------------------------"
    else
        echo "✅ PAT OK: $display_name (Expira: $valid_to)"
    fi
done

echo "✅ Verificação concluída!"