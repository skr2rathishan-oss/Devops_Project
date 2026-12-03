
pipeline {
    agent {
        label 'rootless-user-agent'
    }

    options {
        timestamps()
        disableConcurrentBuilds()
    }

    environment {
        DEPLOY_DIR = '/home/user/taskmanagement/Devops_Project'
        DOCKER_HOST = 'unix:///run/user/1001/docker.sock'
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
            }
        }

        stage('Verify Terraform') {
            steps {
                sh '''
                    set -eu
                    terraform --version
                    aws --version
                '''
            }
        }

        stage('Terraform Init, Validate and Plan') {
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: 'task-manager-aws',
                        usernameVariable: 'AWS_ACCESS_KEY_ID',
                        passwordVariable: 'AWS_SECRET_ACCESS_KEY'
                    ),
                    file(
                        credentialsId: 'task-manager-tfvars',
                        variable: 'TF_VARS_FILE'
                    )
                ]) {
                    sh '''
                        set -eu
                        set +x

                        unset AWS_PROFILE AWS_DEFAULT_PROFILE
                        unset AWS_SESSION_TOKEN AWS_SECURITY_TOKEN

                        export AWS_REGION=ap-southeast-2
                        export AWS_DEFAULT_REGION=ap-southeast-2
                        export AWS_PAGER=""
                        export TF_IN_AUTOMATION=true

                        cd "$WORKSPACE/terraform"

                        echo "Checking Jenkins AWS identity..."
                        aws sts get-caller-identity

                        echo "Checking Terraform variables..."
                        grep -E '^[[:space:]]*(aws_region|vpc_id|subnet_id)[[:space:]]*=' "$TF_VARS_FILE"

                        echo "Checking subnet access..."
                        aws ec2 describe-subnets \
                            --subnet-ids subnet-0283057115dbf3717 \
                            --region ap-southeast-2 \
                            --no-cli-pager

                        echo "Initializing Terraform..."
                        terraform init -input=false -no-color

                        echo "Validating Terraform..."
                        terraform validate -no-color

                        echo "Checking AWS infrastructure..."
                        terraform plan \
                            -input=false \
                            -no-color \
                            -lock-timeout=60s \
                            -var-file="$TF_VARS_FILE"

                        echo "Terraform checks completed successfully"
                    '''
                }
            }
        }

        stage('Verify Docker') {
            steps {
                sh '''
                    set -eu

                    echo "Checking Jenkins user..."
                    whoami
                    id

                    echo "Checking rootless Docker socket..."
                    echo "$DOCKER_HOST"
                    test -S /run/user/1001/docker.sock

                    docker --version
                    docker compose version
                    docker info > /dev/null

                    echo "Docker connection successful"
                '''
            }
        }

        stage('Verify Environment') {
            steps {
                sh '''
                    set -eu

                    test -f "$DEPLOY_DIR/.env" || {
                        echo "Deployment .env file missing"
                        exit 1
                    }

                    cd "$DEPLOY_DIR"

                    docker compose \
                        --env-file "$DEPLOY_DIR/.env" \
                        config --quiet

                    echo "Environment verified"
                '''
            }
        }

        stage('Sync Deployment Directory') {
            steps {
                sh '''
                    set -eu

                    cd "$DEPLOY_DIR"

                    test -z "$(git status --porcelain)" || {
                        echo "Deployment directory has local changes"
                        exit 1
                    }

                    git fetch origin main
                    git merge --ff-only "$GIT_COMMIT"

                    echo "Deployment directory synchronized"
                '''
            }
        }

        stage('Build Docker Images') {
            steps {
                sh '''
                    set -eu

                    cd "$DEPLOY_DIR"

                    docker compose \
                        --env-file "$DEPLOY_DIR/.env" \
                        build client server

                    echo "Docker images built successfully"
                '''
            }
        }

        stage('Push Images to Docker Hub') {
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: 'docker-hub-creds',
                        usernameVariable: 'DOCKER_USER',
                        passwordVariable: 'DOCKER_TOKEN'
                    )
                ]) {
                    sh '''
                        set -eu
                        set +x

                        cd "$DEPLOY_DIR"

                        export DOCKER_CONFIG="$(mktemp -d)"
                        trap 'rm -rf "$DOCKER_CONFIG"' EXIT

                        printf '%s' "$DOCKER_TOKEN" |
                            docker login \
                                -u "$DOCKER_USER" \
                                --password-stdin

                        docker tag \
                            taskmanager-client:latest \
                            "$DOCKER_USER/taskmanager-client:latest"

                        docker tag \
                            taskmanager-server:latest \
                            "$DOCKER_USER/taskmanager-server:latest"

                        docker push \
                            "$DOCKER_USER/taskmanager-client:latest"

                        docker push \
                            "$DOCKER_USER/taskmanager-server:latest"

                        echo "Docker Hub images pushed successfully"
                    '''
                }
            }
        }

        stage('Deploy') {
            steps {
                sh '''
                    set -eu

                    cd "$DEPLOY_DIR"

                    docker compose \
                        --env-file "$DEPLOY_DIR/.env" \
                        up -d --no-build

                    echo "Deployment completed"
                '''
            }
        }

        stage('Verify Deployment') {
            steps {
                sh '''
                    set -eu

                    cd "$DEPLOY_DIR"

                    docker compose \
                        --env-file "$DEPLOY_DIR/.env" \
                        ps

                    docker compose \
                        --env-file "$DEPLOY_DIR/.env" \
                        ps --status running

                    echo "Deployment verification completed"
                '''
            }
        }
    }

    post {
        success {
            echo 'Task Manager CI/CD pipeline completed successfully!'
        }

        failure {
            echo 'Task Manager CI/CD pipeline failed. Check Jenkins console output.'
        }
    }
}
