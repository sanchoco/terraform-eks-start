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
            container('awscli') {
                sh '''
                    set -eu
                    repository=${ECR_REPOSITORY_URI#*/}
                    digest=$(aws ecr batch-get-image \
                        --repository-name "$repository" \
                        --image-ids "imageTag=$IMAGE_TAG" \
                        --query 'images[0].imageId.imageDigest' \
                        --output text)

                    printf '%s\\n' "$digest" | grep -Eq '^sha256:[0-9a-f]{64}$'
                    echo "Git commit: $IMAGE_TAG"
                    echo "ECR digest: $digest"
                '''
            }
        }
    }
}