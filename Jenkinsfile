def lookupImageForCommit() {
    container('awscli') {
        return sh(
            returnStdout: true,
            script: '''
                set -eu
                aws ecr batch-get-image \
                  --repository-name "${ECR_REPOSITORY_URI#*/}" \
                  --image-ids "imageTag=$IMAGE_TAG" \
                  --query 'not_null(images[0].imageId.imageDigest, failures[0].failureCode)' \
                  --output text
            '''
        ).trim()
    }
}

podTemplate(yaml: '''
apiVersion: v1
kind: Pod
spec:
  serviceAccountName: comments-ci
  securityContext:
    fsGroup: 1000
  containers:
    - name: maven
      image: maven:3.9.9-eclipse-temurin-21
      command: ["sleep", "infinity"]
    - name: dynamodb
      image: amazon/dynamodb-local@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86
      args: ["-jar", "/home/dynamodblocal/DynamoDBLocal.jar", "-sharedDb", "-inMemory"]
    - name: buildkit
      image: moby/buildkit:v0.35.1-rootless
      args:
        - --oci-worker-no-process-sandbox
      securityContext:
        runAsUser: 1000
        runAsGroup: 1000
        seccompProfile:
          type: Unconfined
        appArmorProfile:
          type: Unconfined
      volumeMounts:
      - mountPath: /home/user/.local/share/buildkit
        name: buildkitd
      - mountPath: /run/ecr-auth
        name: ecr-auth
        readOnly: true
    - name: awscli
      image: public.ecr.aws/aws-cli/aws-cli:2.42.5
      command: ["sleep", "infinity"]
      securityContext:
        runAsUser: 1000
        runAsGroup: 1000
      volumeMounts:
      - name: ecr-auth
        mountPath: /run/ecr-auth
    - name: yq
      image: mikefarah/yq:4.54.3
      command: ["sleep", "86400"]
      securityContext:
        runAsUser: 1000
        runAsGroup: 1000
  volumes:
    - name: buildkitd
      emptyDir: {}
    - name: ecr-auth
      emptyDir:
        medium: Memory
''') {
    node(POD_LABEL) {
        stage('Checkout') {
            def checkoutInfo = checkout scm
            env.LAST_SUCCESSFUL_COMMIT = checkoutInfo.GIT_PREVIOUS_SUCCESSFUL_COMMIT ?: ''
            env.IMAGE_TAG = sh(script: 'git rev-parse HEAD', returnStdout: true).trim()
            sh 'test -f app/pom.xml'
        }
        if (env.LAST_SUCCESSFUL_COMMIT) {
            def changedPaths = sh(
                script: 'git diff --name-only "$LAST_SUCCESSFUL_COMMIT" HEAD -- app/ Jenkinsfile',
                returnStdout: true
            ).trim()

            if (!changedPaths) {
                echo 'app/과 Jenkinsfile에 변경이 없어 테스트와 이미지 게시를 건너뜁니다.'
                return
            }
        }
        stage('Test and package') {
            container('maven') {
                sh 'curl -sS -o /dev/null --retry 10 --retry-connrefused --retry-delay 1 --max-time 3 http://127.0.0.1:8000/'
                sh 'mvn -B -f app/pom.xml package'
                sh 'test -s app/target/comments.jar'
            }
        }
        stage('Verify AWS role') {
            container('awscli') {
                sh '''
                    set -eu
                    role_matches=$(aws sts get-caller-identity \
                        --query "contains(Arn, ':assumed-role/comments-ci-ecr-push/')" \
                        --output text)
                    test "$role_matches" = "True"
                    echo "Verified AWS role: comments-ci-ecr-push"
                '''
            }
        }
        stage('Prepare ECR auth') {
            container('awscli') {
                sh '''
                    set +x
                    set -eu
                    umask 077

                    registry=${ECR_REPOSITORY_URI%%/*}
                    endpoint=$(aws ecr get-authorization-token \
                        --query 'authorizationData[0].proxyEndpoint' --output text)
                    test "$endpoint" = "https://$registry"

                    token=$(aws ecr get-authorization-token \
                        --query 'authorizationData[0].authorizationToken' --output text)
                    printf '{"auths":{"%s":{"auth":"%s"}}}' "$registry" "$token" \
                        > /run/ecr-auth/config.json
                '''
            }
        }
        stage('Build image') {
            def existing = lookupImageForCommit()
            if (existing ==~ /sha256:[0-9a-f]{64}/) {
                echo "이미 게시한 이미지 재사용: ${env.IMAGE_TAG}"
                return  // 이 Build image 단계만 종료
            }
            if (existing != 'ImageNotFound') {
                error "ECR 이미지 조회 실패: ${existing}"
            }
            container('buildkit') {
                sh '''
                    set -eu
                    export DOCKER_CONFIG=/run/ecr-auth

                    buildctl build \
                        --frontend dockerfile.v0 \
                        --local context=app \
                        --local dockerfile=app \
                        --opt platform=linux/amd64 \
                        --output "type=image,name=$ECR_REPOSITORY_URI:$IMAGE_TAG,push=true"
                '''
            }
        }
        stage('Verify ECR image') {
            def digest = lookupImageForCommit()
            if (!(digest ==~ /sha256:[0-9a-f]{64}/)) {
                error "게시한 이미지의 digest를 확인할 수 없습니다: ${digest}"
            }
            env.IMAGE_DIGEST = digest
            echo "Git ${env.IMAGE_TAG} → ECR ${env.IMAGE_DIGEST}"
        }
        stage('Update dev image digest') {
            container('yq') {
                sh '''
                    set -eu
                    values=deploy/environments/dev.yaml
                    current=$(yq -e '.image.digest' "$values")
                    if [ "$current" != "$IMAGE_DIGEST" ]; then
                        yq -i '.image.digest = strenv(IMAGE_DIGEST)' "$values"
                    fi
                '''
            }

            def changed = sh(
                script: 'git diff --name-only -- deploy/environments/dev.yaml',
                returnStdout: true
            ).trim()

            if (!changed) {
                echo 'dev에 이미 같은 digest가 기록돼 있습니다.'
                return
            }

            sh '''
                set -eu
                git -c user.name=comments-ci -c user.email=comments-ci@example.invalid \
                commit -m "dev 댓글 이미지 갱신: $IMAGE_TAG" -- deploy/environments/dev.yaml
            '''

            withCredentials([gitUsernamePassword(
                credentialsId: 'github-app-digest-writer',
                gitToolName: 'Default'
            )]) {
                sh 'git push origin HEAD:refs/heads/main'
            }
        }
    }
}