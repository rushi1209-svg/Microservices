{{/*
Expand the name of the chart.
*/}}
{{- define "microservices.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "microservices.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "microservices.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "microservices.labels" -}}
helm.sh/chart: {{ include "microservices.chart" . }}
{{ include "microservices.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "microservices.selectorLabels" -}}
app.kubernetes.io/name: {{ include "microservices.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "microservices.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "microservices.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Container environment. Called as: include "microservices.containerEnv" (list $ $svc)

1. Database connection (when database.enabled). The password comes from a Secret
   that the chart's ExternalSecret syncs from AWS Secrets Manager; nothing secret
   is in Git.
2. Non-secret configuration (feature flags, URLs, topic names) from the values
   files: top-level `config` merged with the service's own `config`, so changes
   are reviewed and versioned like code. Secrets must NEVER go in `config`.
*/}}
{{- define "microservices.containerEnv" -}}
{{- $ctx := index . 0 }}
{{- $svc := index . 1 }}
{{- $config := mergeOverwrite (deepCopy ($ctx.Values.config | default dict)) ($svc.config | default dict) }}
{{- if or $ctx.Values.database.enabled $config }}
env:
  {{- if $ctx.Values.database.enabled }}
  - name: DB_HOST
    value: {{ $ctx.Values.database.host | quote }}
  - name: DB_PORT
    value: {{ $ctx.Values.database.port | quote }}
  - name: DB_NAME
    value: {{ required "database.name is required when database.enabled" $ctx.Values.database.name | quote }}
  - name: DB_USER
    value: {{ required "database.user is required when database.enabled" $ctx.Values.database.user | quote }}
  - name: DB_PASSWORD
    valueFrom:
      secretKeyRef:
        name: {{ $ctx.Values.database.secretName }}
        key: {{ $ctx.Values.database.secretKey }}
  {{- end }}
  {{- range $k, $v := $config }}
  - name: {{ $k }}
    value: {{ $v | quote }}
  {{- end }}
{{- end }}
{{- end }}

{{- define "microservices.analysisArgs" }}
  args:
    - name: service
    - name: kong-service
    - name: canary-hash
    - name: p95-threshold-ms
      value: "300"
    - name: max-5xx-ratio
      value: "0.01"
    - name: max-error-ratio
      value: "0.01"
    - name: max-dlq-rate
      value: "0.1"
    - name: max-consumer-lag
      value: "1000"
    - name: max-event-to-map-p95-s
      value: "5"
    - name: max-ws-error-ratio
      value: "0.01"
    - name: max-ws-delivery-p95-ms
      value: "500"
{{- end }}

{{/*
Pod/container hardening shared by every workload (POC-07 Phase C). The Kyverno
policies in kyverno-policies/ require exactly these settings. Node needs a
writable /tmp, so the root filesystem is read-only plus an emptyDir at /tmp.
*/}}
{{- define "microservices.podSecurityContext" -}}
runAsNonRoot: true
runAsUser: 1000
runAsGroup: 1000
seccompProfile:
  type: RuntimeDefault
{{- end }}

{{- define "microservices.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: ["ALL"]
{{- end }}
