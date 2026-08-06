pipeline {
  agent any

  // ── TRIGGER ────────────────────────────────────────────────
  // githubPush() = the "webhook listener". GitHub POSTs to
  //   http://<jenkins>/github-webhook/  and this fires the job.
  // For a local lab without a public URL, comment githubPush()
  // and uncomment pollSCM to check the repo on a timer instead.
  triggers {
    githubPush()
    // pollSCM('H/2 * * * *')
  }

  environment {
    AWS_REGION = 'us-west-2'
    ACCOUNT_ID = '623577190665'
    REPO       = 'hello-ecr'
    CLUSTER    = 'demo-eks'
    REGISTRY   = "${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
    IMAGE      = "${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/hello-ecr"
  }

  stages {
    stage('Checkout') {
      steps { checkout scm }
    }

    stage('Build image') {
      steps {
        // Immutable tag = short git SHA. Never deploy :latest to a cluster.
        script { env.TAG = sh(script: 'git rev-parse --short HEAD', returnStdout: true).trim() }
        sh 'docker build --platform linux/amd64 -t $IMAGE:$TAG .'
      }
    }

    stage('Push to ECR') {
      steps {
        // Uses the Jenkins credential 'aws-creds' (AWS access key/secret).
        // Better in production: give the Jenkins host an IAM role instead.
        withCredentials([[$class: 'AmazonWebServicesCredentialsBinding',
                          credentialsId: 'aws-creds']]) {
          sh '''
            aws ecr get-login-password --region $AWS_REGION \
              | docker login --username AWS --password-stdin $REGISTRY
            docker push $IMAGE:$TAG
          '''
        }
      }
    }

    stage('Deploy to EKS') {
      steps {
        withCredentials([[$class: 'AmazonWebServicesCredentialsBinding',
                          credentialsId: 'aws-creds']]) {
          sh '''
            aws eks update-kubeconfig --name $CLUSTER --region $AWS_REGION
            sed "s|IMAGE_PLACEHOLDER|$IMAGE:$TAG|g" k8s/deployment.yaml | kubectl apply -f -
            kubectl apply -f k8s/service.yaml
            kubectl rollout status deployment/hello-ecr --timeout=180s
          '''
        }
      }
    }
  }

  post {
    success { echo "Deployed $IMAGE:$TAG to $CLUSTER" }
    failure { echo 'Pipeline failed — check the stage logs above.' }
  }
}
